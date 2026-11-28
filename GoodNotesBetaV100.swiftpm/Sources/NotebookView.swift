import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// UIKit owns touch routing. Finger touches navigate; Pencil touches update
// the session model, which is projected to a non-interactive PencilKit surface.
final class NotebookView: UIView, UIEditMenuInteractionDelegate, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    /// V90: Authoritative hosting view controller (`NotebookHostViewController`)
    /// so all Bar 3 / Selection Bar `showPenPanel` child VCs attach to the exact VC
    /// that owns `NotebookView`, preventing `UIViewControllerHierarchyInconsistency`.
    weak var hostViewController: UIViewController?

    /// V99 (#7): Active in-view full-screen modal overlay (Screenshot, Image Crop, Create Object).
    private var activeModalOverlay: UIView? {
        if let v = createObjectOverlay, v.superview != nil { return v }
        if let v = imageCropOverlay, v.superview != nil { return v }
        if let v = screenshotOverlay, v.superview != nil { return v }
        return nil
    }

    /// V99 (#7): True whenever ANY large modal window or presented sheet/picker (Screenshot,
    /// Image Crop, Create Object, Font Manager, Photo Picker, Color Picker, Alert, Share) is active.
    private var hasActiveModalWindow: Bool {
        if activeModalOverlay != nil { return true }
        let host = hostViewController ?? window?.rootViewController
        if let presented = host?.presentedViewController, !presented.isBeingDismissed {
            return true
        }
        return false
    }

    // The opener wins the hit test while its window is open. A bubble can
    // overlap the same button (especially in the first layout after launch).
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // V99 (#7): While a large modal overlay is open, route ALL hit-tests exclusively
        // inside that modal so ZERO background bars, tools, or canvas can respond.
        if let modal = activeModalOverlay {
            let local = modal.convert(point, from: self)
            return modal.hitTest(local, with: event) ?? modal
        }
        if hasActiveModalWindow { return nil }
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
    private let floatingBar = TouchBlockingBarView()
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
    private let imageLassoLabel = UILabel()
    private let imageLassoIcon = UIImageView()
    private let imageLassoSwitch = PencilSwitch()
    private let imageLassoRow = UIView()
    private let textLassoLabel = UILabel()
    private let textLassoIcon = UIImageView()
    private let textLassoSwitch = PencilSwitch()
    private let textLassoRow = UIView()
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
    private let preparedPanelBack = GlassBackButton(frame: .zero)
    private let preparedPanelAdd = GlassIconButton(systemName: "plus", accessibilityLabel: "Bild hinzufügen", pointSize: 14.5)
    // V100 (#5): Proportionally sized icons inside compact 42×42 Liquid Glass header buttons.
    private let preparedPanelSettings = GlassIconButton(systemName: "slider.horizontal.3", accessibilityLabel: "Bild-Einstellungen", pointSize: 13.5)
    private let imagePickerGrid = ImagePickerGridView(frame: .zero)
    private let imageSettingsView = ImageToolSettingsView(frame: .zero)
    private let objectsBrowserView = ObjectsBrowserView(frame: .zero)
    private let objectsSettingsView = ObjectsSettingsView(frame: .zero)
    private var showingImageSettings = false
    private var showingObjectsSettings = false
    private var preparedPanelKind: PreparedTool?
    private var pendingImageAnchorScreen: CGPoint?
    private var systemImageImportDelivered = false
    private var activeImagePlaygroundDelegate: AnyObject?
    private weak var screenshotOverlay: ScreenshotOverlayView?
    private weak var imageCropOverlay: ImageCropOverlayView?
    private weak var createObjectOverlay: CreateObjectOverlayView?
    private var lastCanvasSnapFeedbackTime: TimeInterval = 0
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
        items += [noteLassoLabel, noteLassoIcon, noteLassoSwitch, noteLassoRow,
                  imageLassoLabel, imageLassoIcon, imageLassoSwitch, imageLassoRow,
                  textLassoLabel, textLassoIcon, textLassoSwitch, textLassoRow]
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
    private let historyBar = HistoryBarView()
    private let undoButton = HistoryButton(type: .custom)
    private let redoButton = HistoryButton(type: .custom)
    private let upperShape = CAShapeLayer()
    private let lowerShape = CAShapeLayer()
    private let selectedTile = UIView()
    private let penHoverFrame = UIView()
    private let eraserHoverFrame = UIView()
    private let bar2Left = ["Sidebar", "Search", "World", "ReadOnly"].map { _ in PreparedBarButton(frame: .zero) }
    private let bar2Right = ["AddPage", "Share", "More"].map { _ in PreparedBarButton(frame: .zero) }
    private let sidebarSelectedTile = UIView()
    private let timerSelectedTile = UIView()
    private let timerBar = TimerBarView(frame: .zero)
    private var isTimerBarVisible = false
    private var animatingTimerBar = false
    private let pagesSidebar = PagesSidebarView(frame: .zero)
    private var isSidebarOpen = false
    private var canvasLayoutSidebarWidth: CGFloat = -1
    private let readOnlyLabel = UILabel()
    private var isReadOnlyMode = false
    private var animatingReadOnlyMode = false
    private var penBar2Anchor = false
    /// V100 (#8): Optional explicit screen anchor point for speech-bubble popovers (e.g. Dynamic Point deletion).
    private var penAnchorPointInSelf: CGPoint?

    // V96 (#12) & V97 (#15): Live Forms shape & dynamic line creation state
    private weak var activeFormsTouch: UITouch?
    private var formsDragStartScreen: CGPoint = .zero
    private var formsDragCurrentScreen: CGPoint = .zero
    private var formsHasDragged = false
    private var formsPreviewStroke: InkStroke?
    private var formsFreehandSamples: [StrokeSample] = []
    private var formsFreehandParentNote: UUID?
    private var formsFreehandStartTime: TimeInterval = 0

    // V97 (#15): Dynamic Curve / Elbow Edit-Points state & floating Arrowheads bar
    private var dynamicPointInsertedInGesture = false
    private var dynamicPreInsertBefore: [InkStroke]?
    private var arrowheadBarPopover: ArrowheadBarPopoverView?
    private var arrowheadBarAction: SelectionAction?
    private weak var arrowheadBarAnchor: UIView?

    // V100 (#12): Overhauled Table draw, resize, divider-dot drag-to-delete, and move+leapfrog state
    private weak var activeTableDrawTouch: UITouch?
    private var tableDrawStartScreen: CGPoint = .zero
    private var tableDrawCurrentScreen: CGPoint = .zero
    private var tableDrawHasDragged = false
    private weak var activeTableTouch: UITouch?
    private var tableTouchDownScreen: CGPoint = .zero
    private var tableTouchMoved = false
    private var tableDragSession: TableDragSession?
    private var tablePendingDeleteAxis: TableDividerDot.Axis?
    private var tablePendingDeleteIndex: Int?
    private let tableOverflowBanner = UILabel()
    private var tableOverflowTimer: Timer?

    // V96 (#8): Squeeze Bar circular Undo/Redo timeline scrub state
    private var squeezeScrubOriginal: [InkStroke]?
    private var squeezeScrubRedoMode = false
    private var squeezeScrubStep = 0

    // V97 (#9): Sidebar 30% wider (~358 pt on landscape iPad vs 276 pt previously).
    private var sidebarWidth: CGFloat {
        min(360, max(290, floor(bounds.width * 0.325)))
    }
    private var activeSidebarWidth: CGFloat {
        isSidebarOpen ? sidebarWidth : 0
    }
    private var workspaceLeft: CGFloat { activeSidebarWidth }
    private var workspaceWidth: CGFloat { max(1, bounds.width - workspaceLeft) }
    private var workspaceMidX: CGFloat { workspaceLeft + workspaceWidth * 0.5 }
    private let homeButton = PreparedBarButton(frame: .zero)
    private let performanceDiagnostics = PerformanceDiagnostics()
    private var renderQuality = RenderQualitySettings.default
    private var diagnosticDisplayLink: CADisplayLink?
    private var lastDiagnosticFrameTimestamp: CFTimeInterval?
    private var diagnosticPanelVisible = false
    private let lassoButton = ToolButton(type: .custom)
    private let lassoChevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    private var animatingLassoWidth = false
    private var animatingLaserWidth = false
    private var animatingToolRow = false
    private var toolRowEpoch = 0
    private var animatingSelectedTile = false
    private let lassoDivider = UIView()
    private let rightToolsDivider = UIView()
    private let lassoHoverFrame = UIView()
    private let penButton = ToolButton(type: .custom)
    private let eraserButton = ToolButton(type: .custom)
    private var preparedHoverFrames: [UIView] = []
    /// V97 (#17) / V98 (#12): 3 non-tool utility buttons to the right of Laser Pointer in Bar 2
    /// (Tabelle moved into `PreparedTool.table` so it behaves as a connected tool while keeping its Bar 2 slot).
    private enum Bar2UtilityKind: CaseIterable {
        case zoomView, ruler, timer
        var title: String {
            switch self {
            case .zoomView: return "Zoomansicht"
            case .ruler: return "Lineal"
            case .timer: return "Zeitmesser"
            }
        }
        var blackIcon: String {
            switch self {
            case .zoomView: return "B09ZoomViewBlack"
            case .ruler: return "G12RulerBlack"
            case .timer: return "G12TimerBlack"
            }
        }
    }
    private lazy var bar2UtilityButtons: [(Bar2UtilityKind, ToolButton)] = Bar2UtilityKind.allCases.map {
        ($0, ToolButton(type: .custom))
    }
    private var bar2UtilityHoverFrames: [UIView] = []
    private enum PreparedTool: String, CaseIterable {
        case text, stickers, images, forms, note, laser, table
        var title: String {
            switch self {
            case .text: return "Text"
            case .stickers: return "Objekte"
            case .images: return "Bilder"
            case .forms: return "Formen"
            case .note: return "Notizzettel"
            case .laser: return "Laserpointer"
            case .table: return "Tabelle"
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
            case .table: return "B01Table"
            }
        }
        var hasEmptyDock: Bool { self == .text || self == .forms || self == .note }
        /// Transient panel tools that open a popover window and automatically restore the previous tool on close.
        var isTransientPanel: Bool { self == .images || self == .stickers }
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
    private let pencilKitProjection = PencilKitProjectionView(frame: .zero)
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
    private var barrelRotationOriginRoll: CGFloat = 0
    private var barrelRotationHasMovedOffStart = false
    private var lastRotationSnap: Int?
    private var selectionHiddenForNavigation = false
    private var lassoLiveEditedStrokeIDs: Set<UUID> = []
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

    private var suppressPencilKitModelSync = false
    private var pencilKitProjectionSyncQueued = false
    private var pencilKitModelRevision: UInt64 = 0
    private var pencilKitProjectionRevision: UInt64?
    private var legacyLiveStroke: InkStroke?
    private var pendingHandoffStrokes: [(stroke: InkStroke, layer: Int, revision: UInt64)] = []
    private var liveInkHandoffWork: DispatchWorkItem?
    private var liveInkHandoffGeneration: UInt64 = 0
    // O(1) incremental live-stroke prefix cache for long opaque freehand strokes.
    private var liveFrozenStrokeID: UUID?
    private var liveFrozenSampleCount = 0
    private var liveFrozenContext: CGContext?
    private var liveFrozenScreenRect: CGRect = .null
    private var liveFrozenScale: CGFloat = 1
    private var liveFrozenPencilSoftenedForce: CGFloat = 0
    // GPU-accelerated Lasso transform snapshot (120 FPS) and live direct-handle preview.
    private let lassoTransformClipContainer = UIView(frame: .zero)
    private let lassoTransformPreviewView = UIImageView(frame: .zero)
    private var lassoTransformSnapshotActive = false
    private var lastKnownHasUnderlayImages = false
    private var lastKnownUnderlayImageCount = 0
    private var lassoTransformAwaitingSwap = false
    private var lassoTransformSwapFallbackWork: DispatchWorkItem?
    private var lassoTransformStartRefRect: CGRect = .null
    private var lassoTransformSnapshotPaperRect: CGRect = .null
    private var lassoDirectLiveStrokeID: UUID?
    /// V92: Live Retina vector transform for handle-resizing Sticky Notes, Text Boxes,
    /// and note-attached items in Unified Layer 1 without mid-drag tile re-bakes.
    private var lassoLiveSelectionTransform = false
    // V92 Unified Hide-Once Eraser (Precision, Standard, & Stroke): hide touched strokes once,
    // render remaining pieces on alpha-transparent overlays at 120 FPS, commit once on lift.
    private var precisionEraserHiddenIDs: Set<UUID> = []
    private var precisionEraserActiveLayers: Set<Int> = []
    private var precisionEraserHandoffPieces: [Int: [InkStroke]] = [:]
    private var precisionEraserAwaitingSwap = false
    private var precisionEraserSwapFallbackWork: DispatchWorkItem?
    private var selectedTileEpoch: UInt64 = 0
    private var page = NotebookPage() {
        didSet {
            pencilKitModelRevision &+= 1
            guard !suppressPencilKitModelSync else { return }
            if activePencil != nil, tool != .eraser, tool != .lasso, preparedTool == nil {
                syncLegacyLiveInk()
            } else {
                schedulePencilKitProjectionSync()
            }
        }
    }
    // A bounded page-coordinate cache. The visible rectangle plus a 128pt
    // reference margin is split into small tiles, each retaining the four
    // compositing layers independently (marker, ink, tape, notes).
    private struct InkTileKey: Hashable {
        let x: Int
        let y: Int
    }
    private struct InkTile {
        var layers: [CGLayer?] = [nil, nil, nil, nil]
        var scale: CGFloat = 1
        var strokeCount: Int = 0
        var renderQuality = RenderQualitySettings.default
        var lastUse: UInt64 = 0
        var estimatedBytes: Int = 0
    }
    private let inkTileSize: CGFloat = 256
    private let inkTileRasterLimit: CGFloat = 1024
    private let inkTileViewportMargin: CGFloat = 128
    private let inkTileCandidateMargin: CGFloat = 32
    private let inkTileBleed: CGFloat = 4
    private let inkTileInteractiveRasterScaleLimit: CGFloat = 2
    private let inkTileMemoryLimit = 96 * 1024 * 1024
    private var inkTiles: [InkTileKey: InkTile] = [:]
    private var inkTileCacheBytes = 0
    private var inkTileAccessClock: UInt64 = 0
    private var inkCacheViewportRect: CGRect = .null
    private var inkCacheBasePageWidth: CGFloat = 0
    private var inkTileBakeLink: CADisplayLink?
    private var inkLayerCount = -1
    private var strokeIndex: [UUID: Int] = [:]
    private var strokeIndicesByID: [UUID: [Int]] = [:]
    private var strokeIndicesByNoteParent: [UUID: [Int]] = [:]
    private var noteIndices: [Int] = []
    private var tableIndices: [Int] = []
    private var layerBuckets: [[Int]] = [[], [], [], []]
    // Live gesture edits are isolated from the retained page raster. Selection
    // transforms keep only selected slots live; erasing stages local fragments
    // by stable original slot until touch-up.
    private var transformPreviewIndices: [Int] = []
    private var transformPreviewIndicesByLayer: [[Int]] = [[], [], [], []]
    private var transformPreviewIDs: Set<UUID> = []
    private var transformPrimarySource: InkStroke?
    private var transformBackdropRect: CGRect = .null
    private var transformBackdropLayers: [CGLayer?] = [nil, nil, nil, nil]
    private var transformBackdropReady = false
    private var transformDirtyRect: CGRect = .null
    private var strokeBoundsCache: [UUID: CGRect] = [:]
    // Grid coordinates are page-normalized, projected onto a canonical 720pt
    // reference page. This keeps its 96-unit cells stable across zoom/rotation;
    // canvas queries are converted back to these same reference coordinates.
    private let spatialReferenceWidth: CGFloat = 720
    private var spatialCell: CGFloat = 96
    private var spatialGrid: [Int: [UUID]] = [:]
    // inkLayerCount is the immutable prefix represented by every retained
    // tile. A live stroke stays above the four cached layers until touch-up.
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

    /// Coalesce canvas invalidations while asking UIKit to redraw only their union.
    private func invalidateInk(_ rect: CGRect) {
        guard !rect.isNull, !rect.isEmpty else { return }
        let clipped = rect.intersection(bounds)
        guard !clipped.isNull, !clipped.isEmpty else { return }
        performanceDiagnostics.increment(.drawInvalidations)
        if bounds.width > 0, bounds.height > 0,
           clipped.width * clipped.height >= bounds.width * bounds.height * 0.8 {
            performanceDiagnostics.increment(.wideDrawInvalidations)
        }
        pendingInkRect = pendingInkRect.isNull ? clipped : pendingInkRect.union(clipped)
        if fingerScrollView.superview == nil || pencilKitProjection.superview == nil {
            setNeedsDisplay(pendingInkRect)
        }
    }

    /// Page-normalized coordinates to canvas points.
    @inline(__always)
    private func canvasPoint(_ x: Double, _ y: Double, frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + CGFloat(x) * frame.width,
                y: frame.minY + CGFloat(y) * frame.height)
    }

    private func inkWidth(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        // Keep live and hover widths faithful: 0.1 mm and 0.2 mm must not be
        // flattened to the same preview diameter by an old 0.7 pt floor.
        max(0.05, CGFloat(max(0.1, stroke.appearance.widthMM) / 148) * frame.width)
    }

    private func inkPadding(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        let multiplier: CGFloat
        if stroke.tool == .pencil { multiplier = 2.6 }
        else if stroke.tool == .fineliner && stroke.appearance.kind == "brush" { multiplier = 8 }
        else if stroke.tool == .fineliner && stroke.appearance.kind == "fountain" { multiplier = 3.5 }
        else { multiplier = 1.6 }
        return inkWidth(for: stroke, frame: frame) * multiplier + 8
    }

    /// Conservative stroke bounds for cache commits and non-live mutations.
    private func dirtyRect(for stroke: InkStroke, frame: CGRect) -> CGRect {
        if stroke.isTable, let td = stroke.tableData {
            let b = td.bounds
            let rect = CGRect(x: frame.minX + b.minX * frame.width,
                              y: frame.minY + b.minY * frame.height,
                              width: b.width * frame.width,
                              height: b.height * frame.height)
            let pad = max(4, frame.width * CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / 148.0 + 4)
            return rect.insetBy(dx: -pad, dy: -pad)
        }
        if stroke.isNote {
            let note = StickyNoteGeometry.rect(stroke)
            let rect = CGRect(x: frame.minX + note.minX * frame.width,
                              y: frame.minY + note.minY * frame.height,
                              width: note.width * frame.width,
                              height: note.height * frame.height)
            // Include the sheet/fold shadow in the canonical tile footprint.
            // Derive metric scale from spatialReferenceWidth (never inkCacheBasePageWidth,
            // which is 0 under PencilKit projection and previously overflowed by 720×).
            let padding = max(12, 20 * frame.width / spatialReferenceWidth)
            return rect.insetBy(dx: -padding, dy: -padding)
        }
        let points = stroke.shape?.points() ?? stroke.samples.map(\.point)
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let a = canvasPoint(Double(minX), Double(minY), frame: frame)
        let b = canvasPoint(Double(maxX), Double(maxY), frame: frame)
        // Tape casts a small offset shadow; all nibs and shape strokes are
        // otherwise covered by inkPadding. Never widen a one-stroke change to
        // the whole page merely because it is a shape or tape.
        let pad = inkPadding(for: stroke, frame: frame) +
            (stroke.tool == .tape ? 8 : 0)
        let width = max(abs(b.x - a.x) + 2 * pad, inkWidth(for: stroke, frame: frame) * 4)
        let height = max(abs(b.y - a.y) + 2 * pad, inkWidth(for: stroke, frame: frame) * 4)
        return CGRect(x: (a.x + b.x - width) / 2,
                      y: (a.y + b.y - height) / 2, width: width, height: height)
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
        renderInk(ghost, in: ctx, frame: frame, preview: false, opacity: 0.55,
                  stage: .predictedGhost)
    }

    /// Invalidate the bounded tail that smoothing or the current nib can alter.
    private func invalidateInkTail() {
        // Erasing invalidates its interpolated local sweep in eraseAtPoints;
        // invalidating the whole view here would defeat the spatial draw query.
        if tool == .eraser { return }
        guard let stroke = page.strokes.last, !stroke.samples.isEmpty else {
            invalidateInk(bounds)
            pencilKitProjection.invalidateLiveInk()
            return
        }
        guard tool != .drawShape, stroke.shape == nil, !stroke.isNote else {
            invalidateInk(bounds)
            pencilKitProjection.invalidateLiveInk()
            return
        }
        let frame = pageFrame
        let count = stroke.samples.count
        let straightTape = stroke.tool == .tape && stroke.appearance.straightTape
        let adjusted = effectiveStabilization(for: stroke)
        let radius = stabilizationRadius(for: adjusted)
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
        let dirty = CGRect(x: (a.x + b.x - width) / 2,
                           y: (a.y + b.y - height) / 2,
                           width: width, height: height)
        invalidateInk(dirty)
        pencilKitProjection.invalidateLiveInk(dirty)
    }

    private func invalidateInkLayers() {
        cancelInkTileBake()
        inkLayerCount = -1
        inkTiles.removeAll(keepingCapacity: true)
        inkTileCacheBytes = 0
        inkCacheViewportRect = .null
    }
    private struct HistoryEntry {
        let before: [InkStroke]
        let after: [InkStroke]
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
    private var lassoIncludeImages = UserDefaults.standard.object(
        forKey: "goodnotes.lassoFilter.Bilder") as? Bool ?? true
    private var lassoIncludeText = UserDefaults.standard.object(
        forKey: "goodnotes.lassoFilter.Text") as? Bool ?? true
    private var externalDropActive = false
    private var externalDropLockedOffset: CGPoint?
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
    // Zoom-independent screen diameters: 1.25× of the 28/50/80 pt Bar-3 rings
    // (35 / 62.5 / 100 pt) so all three sizes are visibly distinct at any zoom.
    private let eraserScreenDiameters: [CGFloat] = [35, 62.5, 100]
    private enum PreviousToolBeforeEraser: Equatable {
        case drawing(DrawingTool)
        case prepared(PreparedTool)
    }
    private var previousToolBeforeEraser: PreviousToolBeforeEraser?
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
    private var pageSize: CGSize = .zero {
        didSet { if !syncingFingerScrollView { updatePencilKitSurfaceGeometry() } }
    }
    private var canvasRect: CGRect = .zero {
        didSet { if !syncingFingerScrollView { updatePencilKitSurfaceGeometry() } }
    }
    private var zoom: CGFloat = 1 {
        didSet { if !syncingFingerScrollView { updatePencilKitSurfaceGeometry() } }
    }
    private var gestureZoom: CGFloat = 1
    private var pinchStartZoom: CGFloat = 1
    private var pinchStartScale: CGFloat = 1
    private var pinchStartDistance: CGFloat = 0
    // At maximum zoom only 30 % of the sheet width remains visible. Derive it
    // from the real viewport instead of assuming the page fills the canvas.
    private var effectiveMaximumZoom: CGFloat {
        guard pageSize.width > 0, canvasRect.width > 0 else { return 1 / 0.30 }
        return max(1 / 0.30, canvasRect.width / (pageSize.width * 0.30))
    }
    private var pan: CGPoint = .zero {
        didSet { if !syncingFingerScrollView { updatePencilKitSurfaceGeometry() } }
    }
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
    private let fingerScrollView = FingerCanvasScrollView()
    private let fingerScrollContent = UIView()
    private var lastFingerCanvasRect: CGRect = .zero
    private var lastFingerContentSize: CGSize = .zero
    private var syncingFingerScrollView = false
    private var fingerScrollDidMove = false
    private var needsFingerInsetSettle = false
    private var recognizerPinching = false
    private var recognizerPinchCenter: CGPoint = .zero
    private var activePencil: UITouch? {
        didSet { updateFingerScrollViewTouchPolicy() }
    }
    private var strokeStart: TimeInterval = 0
    private var lastEraserPoint: CGPoint?
    private var eraserDirtyRegion: CGRect = .null
    // inkLayerCount describes the retained pixels before the live erase began.
    private var eraserCachedStrokeCount = -1
    // Eraser edits are staged by original slot during contact; the page and its
    // spatial index remain stable until lift, avoiding a full rebuild per sample.
    private var eraserWorkingStrokes: [Int: [InkStroke]] = [:]
    private var spring: CADisplayLink?
    private var springLastTimestamp: CFTimeInterval = 0
    private var springPanTarget: CGPoint = .zero
    private var springFreezePanTarget = false
    private var springAnchorScreen: CGPoint?
    private var springAnchorPage: CGPoint?
    private var hoverActive = false
    private var hasSeenPencilHover = false
    private var observedPencilRoll = false
    private var currentNibRoll: CGFloat = 0
    private let fountainHoverForce: CGFloat = 0
    private let brushHoverForce: CGFloat = 0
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
    private let formsDock = FormsDockView()
    private var squeezeMoveHintView: UIView?
    private var squeezeMoveHintDismiss: DispatchWorkItem?
    private var isSqueezeMoveDragging = false
    private enum TextSelectionMode {
        case none
        /// "Text bearbeiten": solid border ONLY, live UITextView + Bar 3, no handles/rotation.
        case textEdit
        /// "Textfeld bearbeiten": solid border + ONLY left/right width handles [6, 7] + top rotation handle.
        case textBoxEdit
    }
    private let textDock = TextDockView()
    private var activeTextFormatting: TextFormatting = TextToolPreferences.shared.formatting
    private var activeTextPopoverControl: TextDockView.Control?
    private var activeSelectionTextAction: SelectionAction?
    private var textSelectionMode: TextSelectionMode = .none
    /// V88 (#15) + V92: Ephemeral in-memory pin flag — resets to `false` on every app restart
    /// and automatically expires whenever the user leaves the text creation workflow.
    private var isTextToolPinned = false
    /// Tracks whether the current `.textEdit` -> `.textBoxEdit` workflow originated from the
    /// Text tool so clearing the selection returns to `.text` when `isTextToolPinned` is active.
    private var returnToTextToolWhenCleared = false
    private var toolBeforeTextTool: DrawingTool = .fineliner
    private var preparedBeforeTextTool: PreparedTool?
    private var editingTextStrokeID: UUID?
    private var editingTextBeforeStrokes: [InkStroke]?
    private var editingTextWasNewlyCreated = false
    private var textEditorIsAutoGrowing = false
    private var textEditorAnchorPointNorm: CGPoint = .zero
    private var activeTypingFormatting: TextFormatting = TextToolPreferences.shared.formatting
    private var textEditorLastAppliedScale: CGFloat = 0
    private var activeKeyboardHeight: CGFloat = 0
    private var transformLastScreenPoint: CGPoint = .zero
    private var transformStartScreenPoint: CGPoint = .zero
    private var transformHadSignificantMotion = false
    private var settlingFingerScrollInsets = false
    private var liveStrokeSpeedPtPerSec: CGFloat = 0
    private var lastPencilSpeedPoint: CGPoint?
    private var lastPencilSpeedTime: TimeInterval = 0
    private let textEditorContainer = TextEditorHostView()
    private let textEditorView = NotebookTextView()
    private let textEditorMovePill = UIView()
    private let textEditorWidthHandle = UIView()
    private var textEditorMoveStartNormalized: CGPoint = .zero
    private var textEditorMoveStartRect: CGRect = .zero
    private var textEditorWidthStartRatio: CGFloat = 0.36
    private var textEditorWidthStartScreenX: CGFloat = 0
    private var activePenFamily: PenFamily {
        PenFamily.allCases.first(where: { $0.drawingTool == tool }) ?? .main
    }

    private enum DockEdge: String { case top, left, right, bottom }
    private var barHeight: CGFloat { 50 } // Room for square Bar-3 controls.
    private var barCornerRadius: CGFloat { 23 } // Outward Bar-2 arcs reach this far below its body.
    // V97 (#13): Slightly more compact Bar 1 (~130 px @2x = 65 pt total) so Bar 2 and canvas shift up cleanly.
    private var upperGreenBaseHeight: CGFloat { 33.0 }
    private var secondBarHeight: CGFloat { 46 } // Larger toolbar and tool targets.
    private func resolvedStatusInset() -> CGFloat {
        max(32, max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0) + 4)
    }
    /// V97 (#13): Detects iPad windowed / Stage Manager / iPadOS 26 traffic-light controls
    /// occupying top-left so the Home button shifts cleanly to their right.
    private func hasTopLeftWindowControls() -> Bool {
        let topSafe = max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0)
        if topSafe >= 28 { return true }
        if let win = window {
            let screenBounds = win.screen.bounds
            if win.bounds.width < screenBounds.width - 2 ||
               win.bounds.height < screenBounds.height - 2 {
                return true
            }
        }
        return false
    }
    // Compact eraser dock: contiguous size rings instead of three huge cells.
    private var dockSize: CGSize { dockSize(for: floatingDock) }
    private func dockSize(for edge: DockEdge) -> CGSize {
        let side: Bool = edge == .left || edge == .right
        let horizWidth = workspaceWidth
        if let preparedTool, preparedTool.hasEmptyDock {
            if preparedTool == .text {
                let target: CGFloat = side
                    ? TextDockView.verticalPreferredHeight
                    : TextDockView.horizontalPreferredWidth
                let limit: CGFloat = side ? max(220, bounds.height - 160) : max(240, horizWidth - 20)
                return CGSize(width: min(limit, target), height: barHeight)
            }
            if preparedTool == .forms {
                let limit: CGFloat = side ? max(240, bounds.height - 160) : max(240, horizWidth - 20)
                return CGSize(width: min(limit, FormsDockView.preferredWidth), height: barHeight)
            }
            return CGSize(width: min(horizWidth - 20, preparedTool == .note ? 430 : 320),
                          height: barHeight)
        }
        if tool == .eraser {
            let limit: CGFloat = side ? 270 : 366
            let width: CGFloat = min(horizWidth - 20, limit)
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
    private var eraserRadius: CGFloat {
        eraserScreenDiameters[eraserSizeIndex] * 0.5 * eraserMode.radiusFactor
    }
    private var eraserRadiusInPage: CGFloat {
        eraserRadius / max(1, pageFrame.width)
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
        floatingBar.addSubview(textDock)
        floatingBar.addSubview(formsDock)
        noteDock.onSelect = { [weak self] _, pencil in
            guard let self else { return }
            self.interactionFeedback(self.noteDock, pencil: pencil)
            self.syncSqueezeRingState()
        }
        textDock.onSelectControl = { [weak self] control, source, fromPencil in
            self?.handleTextDockControl(control, from: source, fromPencil: fromPencil)
        }
        formsDock.onSelectSubTool = { [weak self] subTool, source, fromPencil in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: fromPencil)
            // V96 (#12): Any Bar 3 action closes open Forms popovers immediately.
            if self.penPanel != nil { self.closePenPanel(animated: true) }
            if self.openPopover != nil { self.closePopover(animated: true) }
            guard FormsToolPreferences.shared.selectedSubTool != subTool else { return }
            FormsToolPreferences.shared.selectedSubTool = subTool
            self.formsDock.display(subTool: subTool,
                                   colorHex: FormsToolPreferences.shared.colorHex,
                                   animated: true)
        }
        formsDock.onThickness = { [weak self] source, fromPencil in
            guard let self, self.activePencil == nil else { return }
            self.openFormsStrokeSettings(from: source, fromPencil: fromPencil)
        }
        formsDock.onColor = { [weak self] source, fromPencil in
            guard let self, self.activePencil == nil else { return }
            self.openFormsColorPicker(from: source, fromPencil: fromPencil)
        }
        formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                          colorHex: FormsToolPreferences.shared.colorHex,
                          animated: false)
        configureTextEditorOverlay()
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
        historyBar.addGestureRecognizer(scrub)
        undoTimeline.isUserInteractionEnabled = false
        undoTimeline.isHidden = true
        historyBar.insertSubview(undoTimeline, at: 0)
        configurePopover()
        penBubble.clipsContentToBody = true
        penBubble.isHidden = true
        addSubview(penBubble)
        let dismiss = OutsidePopoverTouch(target: nil, action: nil)
        dismiss.cancelsTouchesInView = false
        dismiss.delaysTouchesBegan = false
        dismiss.outsideTouch = { [weak self] touch, point in
            guard let self else { return }
            if !self.squeezeRing.isHidden {
                if self.isSqueezeMoveDragging || self.squeezeRing.isHistoryScrubbing { return }
                // V88 (#2, #11): Tapping directly on the Squeeze radial arc
                // absorbs the touch and keeps the bar open.
                let ringPt = self.squeezeRing.convert(point, from: self)
                if self.squeezeRing.containsArcPoint(ringPt) {
                    return
                }
                // V98 (#1): Genuine finger taps outside the Squeeze Bar MUST always dismiss it!
                // Only ignore genuinely massive resting-palm contacts (majorRadius >= 44) or
                // incidental touches while the Apple Pencil tip is actively pressed on screen.
                if touch.type != .pencil {
                    let isRestingPalm = touch.majorRadius >= 44 || self.activePencil != nil
                    if isRestingPalm {
                        return
                    }
                }
                self.hideSqueezeRing()
            }
            let onToolbar = [self.barContainer, self.floatingBar, self.historyBar,
                             self.selectionBar].contains { surface in
                !surface.isHidden && (touch.view?.isDescendant(of: surface) == true ||
                    surface.convert(surface.bounds, to: self).contains(point))
            }
            let onArrowheadBar = self.arrowheadBarPopover.map { bar in
                !bar.isHidden && (touch.view?.isDescendant(of: bar) == true ||
                    bar.frame.contains(point))
            } ?? false
            if onToolbar || onArrowheadBar { return } // UIKit button .touchUpInside owns ALL window toggles.
            // Do not dismiss a toolbar window on touch-down. Its opener's
            // touch-up owns the toggle, even if a pointer overlaps the shell.
            if touch.type == .pencil && self.containsPage(point) &&
               (self.penPanel != nil || self.openPopover != nil || self.preparedPanelKind != nil || self.arrowheadBarPopover != nil) &&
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
                self.closeArrowheadBar(animated: true)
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
                self.closeArrowheadBar(animated: true)
            }
        }
        addGestureRecognizer(dismiss)
        // The upper bar's real circular corners reveal the light green bar underneath.
        barContainer.addSubview(lowerBar)
        barContainer.addSubview(upperBar)
        // V96 (#11): White pill shown behind the leftmost Sidebar button ONLY while the sidebar is open.
        sidebarSelectedTile.backgroundColor = .white
        sidebarSelectedTile.layer.cornerRadius = 11
        sidebarSelectedTile.alpha = 0
        sidebarSelectedTile.isUserInteractionEnabled = false
        lowerBar.addSubview(sidebarSelectedTile)
        timerSelectedTile.backgroundColor = .white
        timerSelectedTile.layer.cornerRadius = 13
        timerSelectedTile.alpha = 0
        timerSelectedTile.isUserInteractionEnabled = false
        lowerBar.addSubview(timerSelectedTile)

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
                let isSidebarBtn = (button === bar2Left[0])
                let isReadOnlyBtn = (button === bar2Left[3])
                let isMoreBtn = (button === bar2Right[2])
                if isSidebarBtn || isReadOnlyBtn {
                    button.suppressPressFlash = true
                    button.animatePressScale = true
                }
                if isSidebarBtn {
                    button.onPressedChange = { [weak self] in self?.updateSidebarTilePress() }
                }
                if isReadOnlyBtn {
                    // V96 (#1): Animate the entire Read-Only pill (including white background) on tap.
                    button.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
                }
                button.accessibilityLabel = (isSidebarBtn || isReadOnlyBtn || isMoreBtn)
                    ? labels[index]
                    : (labels[index] + " (noch ohne Funktion)")
                button.layer.cornerRadius = 10
                button.onActivation = { [weak self] view, pencil in
                    guard let self else { return }
                    if pencil { self.buttonFeedback(view, wasPencil: true) }
                    else { self.legacyFeedback.selectionChanged() }
                    if isSidebarBtn {
                        self.toggleSidebar()
                    } else if isReadOnlyBtn {
                        self.toggleReadOnlyMode()
                    } else if isMoreBtn {
                        self.toggleMorePopover()
                    }
                }
                button.onHoverEntry = { [weak self] view in
                    guard let self, #available(iOS 17.5, *) else { return }
                    let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: self)
                    self.canvasFeedback.alignmentOccurred(at: point)
                }
                lowerBar.addSubview(button)
            }
        }
        // V94: Compact "Nur lesen" label revealed inside bar2Left[3] when Read-Only mode is active.
        readOnlyLabel.text = "Nur lesen"
        readOnlyLabel.font = AppTheme.futuraDemi(13)
        readOnlyLabel.adjustsFontSizeToFitWidth = true
        readOnlyLabel.minimumScaleFactor = 0.85
        readOnlyLabel.textColor = UIColor(red: 0.06, green: 0.34, blue: 0.25, alpha: 1)
        readOnlyLabel.alpha = 0
        readOnlyLabel.isUserInteractionEnabled = false
        bar2Left[3].addSubview(readOnlyLabel)
        homeButton.setArtwork(BlattwerkArtwork.fixed("BWHomeWhite", traits: traitCollection))
        homeButton.iconSize = 22 // Original white art, not a tinted configuration image.
        // V98 (#6): Slightly smaller, sleeker hover & click background around the Home icon.
        homeButton.hoverHaloSize = 30
        homeButton.pressFlashSize = 30
        homeButton.haloCornerRadius = 9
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
        // V92: Keep Bar 2 chevrons medium-gray in both Light and Dark Mode
        // (selected tile stays white in both appearances!).
        lassoChevron.tintColor = UIColor(white: 0.42, alpha: 1)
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
                laserChevron.tintColor = UIColor(white: 0.42, alpha: 1)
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
        // V97 (#17) / V98 (#12): Divider right of Laser Pointer + utility buttons with haptics
        // (Zoomansicht, Lineal, Tabelle [via PreparedTool.table], Zeitmesser).
        rightToolsDivider.backgroundColor = AppTheme.border
        lowerBar.addSubview(rightToolsDivider)
        for (kind, button) in bar2UtilityButtons {
            button.setArtwork(UIImage(named: kind.blackIcon, in: .module, compatibleWith: nil))
            button.accessibilityLabel = kind.title
            button.layer.cornerRadius = 10
            if kind == .timer {
                button.onPressedChange = { [weak self] in self?.updateTimerTilePress() }
            }
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                if button.wasPressedByPencil {
                    self.buttonFeedback(button, wasPencil: true)
                } else {
                    self.legacyFeedback.selectionChanged()
                }
                if kind == .timer {
                    self.toggleTimerBar(animated: true)
                }
            }, for: .touchUpInside)
            let hover = UIView()
            hover.backgroundColor = AppTheme.toolHover
            hover.layer.cornerRadius = 13
            hover.alpha = 0
            hover.isUserInteractionEnabled = false
            bar2UtilityHoverFrames.append(hover)
            lowerBar.addSubview(hover)
            button.hoverFrame = hover
            lowerBar.addSubview(button)
        }
        lowerBar.insertSubview(selectedTile, belowSubview: bar2Left[0])
        if let timerBtn = bar2UtilityButtons.first(where: { $0.0 == .timer })?.1 {
            lowerBar.insertSubview(timerSelectedTile, belowSubview: timerBtn)
        }
        barContainer.extraButtons += preparedButtons.map { $0.1 } + bar2UtilityButtons.map { $0.1 }
        barContainer.lassoButton = lassoButton
        barContainer.penButton = penButton
        barContainer.eraserButton = eraserButton
        refreshSelection()

        // V100 (#13): Floating Zeitmesser bar sliding right-to-left below Bar 2 on the right,
        // matching HistoryBarView's design & screen margins.
        timerBar.isHidden = true
        timerBar.alpha = 0
        timerBar.onSizeChanged = { [weak self] in
            self?.layoutTimerBar(animated: true)
        }
        timerBar.onTimeButtonTapped = { [weak self] source, wasPencil in
            guard let self else { return }
            self.interactionFeedback(source, pencil: wasPencil)
            self.showTimerSettingsPopover(from: source)
        }
        timerBar.onCloseTapped = { [weak self] _ in
            self?.setTimerBarVisible(false, animated: true)
        }
        timerBar.onActionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        addSubview(timerBar)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTimerFinished),
            name: TimerEngine.didFinishNotification,
            object: nil)
        if TimerEngine.shared.consumeAutoShowOnLaunch() {
            isTimerBarVisible = true
            timerBar.isHidden = false
            timerBar.alpha = 1
            timerSelectedTile.alpha = 1
            squeezeRing.isTimerActive = true
        }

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
        pencilKitProjection.drawFills = { [weak self] context, dirty in
            guard let self else { return }
            self.drawPencilKitShapeFills(in: context, dirty: dirty)
        }
        pencilKitProjection.drawUnderlayObjects = { [weak self] context, dirty in
            guard let self else { return }
            self.drawPencilKitUnderlayObjects(in: context, dirty: dirty)
        }
        pencilKitProjection.hasAnyUnderlayObjects = { [weak self] in
            guard let self else { return false }
            return self.hasUnderlayPaperImages()
        }
        pencilKitProjection.didPaperInkChangeUnderlayMembership = { [weak self] in
            guard let self else { return false }
            let nowHasUnderlay = self.hasUnderlayPaperImages()
            let nowCount = self.underlayPaperImageCount()
            let changed = (nowHasUnderlay != self.lastKnownHasUnderlayImages) ||
                (nowCount != self.lastKnownUnderlayImageCount)
            self.lastKnownHasUnderlayImages = nowHasUnderlay
            self.lastKnownUnderlayImageCount = nowCount
            return changed
        }
        pencilKitProjection.drawObjects = { [weak self] context, dirty in
            guard let self else { return }
            self.drawPencilKitObjects(in: context, dirty: dirty)
        }
        pencilKitProjection.hasAnyObjects = { [weak self] in
            guard let self else { return false }
            if !self.noteIndices.isEmpty { return true }
            return self.page.strokes.contains {
                $0.isNote || $0.noteParent != nil || ($0.isImage && !$0.isLocked) || $0.isText
            }
        }
        // V92 Unified Layer 1: Main-thread snapshot callbacks for Text Boxes & Sticky Notes (+ children).
        pencilKitProjection.snapshotTextBox = { [weak self] stroke, scale in
            self?.snapshotTextBoxForLayer1(stroke, scale: scale)
        }
        pencilKitProjection.snapshotStickyNoteGroup = { [weak self] note, children, scale in
            self?.snapshotStickyNoteGroupForLayer1(note, children: children, scale: scale)
        }
        pencilKitProjection.isHidden = true
        pencilKitProjection.drawLiveInk = { [weak self] context, dirty in
            self?.drawLiveInk(in: context, dirty: dirty)
        }
        pencilKitProjection.drawLiveInkForLayer = { [weak self] context, dirty, layer in
            self?.drawLiveInk(in: context, dirty: dirty, layer: layer)
        }
        // The committed tiles and the live vector must never be visible in the
        // same frame. Remove handoff overlays in the exact turn the tiles swap in.
        pencilKitProjection.onCommittedTilesSwapped = { [weak self] in
            guard let self else { return }
            self.handleCommittedTilesSwapped()
        }
        pencilKitProjection.coordinateHostView = self
        fingerScrollView.backgroundColor = .clear
        fingerScrollView.isOpaque = false
        fingerScrollView.contentInsetAdjustmentBehavior = .never
        fingerScrollView.showsHorizontalScrollIndicator = false
        fingerScrollView.showsVerticalScrollIndicator = false
        fingerScrollView.delaysContentTouches = false
        fingerScrollView.clipsToBounds = true
        fingerScrollView.bounces = true
        fingerScrollView.bouncesZoom = true
        fingerScrollView.alwaysBounceHorizontal = true
        fingerScrollView.alwaysBounceVertical = true
        fingerScrollView.decelerationRate = .normal
        fingerScrollView.minimumZoomScale = 1
        fingerScrollView.delegate = self
        fingerScrollView.panGestureRecognizer.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.panGestureRecognizer.cancelsTouchesInView = false
        fingerScrollView.pinchGestureRecognizer?.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.pinchGestureRecognizer?.cancelsTouchesInView = false
        fingerScrollView.shouldClaimDirectTouchAtPoint = { [weak self] scrollPoint in
            guard let self, !self.selectedIDs.isEmpty, self.activePencil == nil else { return false }
            if self.transformTouch?.type == .direct { return true }
            let location = self.fingerScrollView.convert(scrollPoint, to: self)
            return self.pointHitsActiveSelectionControlOrBody(location)
        }
        let fingerTap = UITapGestureRecognizer(target: self, action: #selector(handleFingerCanvasTap(_:)))
        fingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerTap.cancelsTouchesInView = false
        fingerTap.delaysTouchesBegan = false
        fingerTap.delegate = self
        fingerScrollView.addGestureRecognizer(fingerTap)
        let fingerLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleFingerCanvasLongPress(_:)))
        fingerLongPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerLongPress.minimumPressDuration = 0.55
        fingerLongPress.allowableMovement = 8
        fingerLongPress.cancelsTouchesInView = false
        fingerLongPress.delaysTouchesBegan = false
        fingerLongPress.delegate = self
        fingerScrollView.addGestureRecognizer(fingerLongPress)
        // The zoomed UIScrollView content IS the white paper sheet and hosts
        // the PencilKit ink projection so paper, shadow, and ink transform
        // atomically on GPU during native pinch/pan/inertia with zero lag.
        fingerScrollContent.backgroundColor = .white
        fingerScrollContent.isOpaque = false
        fingerScrollContent.clipsToBounds = false
        fingerScrollContent.isUserInteractionEnabled = false
        fingerScrollContent.layer.shadowColor = UIColor.black.cgColor
        fingerScrollContent.layer.shadowOffset = CGSize(width: 0, height: 9)
        fingerScrollContent.layer.shadowRadius = 11
        fingerScrollContent.layer.shadowOpacity = 0.21
        fingerScrollContent.addSubview(pencilKitProjection)
        lassoTransformClipContainer.backgroundColor = .clear
        lassoTransformClipContainer.isOpaque = false
        lassoTransformClipContainer.isUserInteractionEnabled = false
        lassoTransformClipContainer.clipsToBounds = true
        lassoTransformPreviewView.backgroundColor = .clear
        lassoTransformPreviewView.isOpaque = false
        lassoTransformPreviewView.isUserInteractionEnabled = false
        lassoTransformPreviewView.contentMode = .scaleToFill
        lassoTransformPreviewView.isHidden = true
        lassoTransformClipContainer.addSubview(lassoTransformPreviewView)
        fingerScrollContent.addSubview(lassoTransformClipContainer)
        fingerScrollView.addSubview(fingerScrollContent)
        insertSubview(fingerScrollView, at: 0)
        selectionOverlay.isHidden = true
        insertSubview(selectionOverlay, aboveSubview: fingerScrollView) // Custom Lasso stays above projected/live ink.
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
        // V99 (#10): Red bottom warning banner shown whenever table resizing/insertion shifts
        // page content past the right or bottom page margin.
        tableOverflowBanner.text = "Warnung: Einige Inhalte sind durch eine Tabelle hinter den Rand verrutscht!"
        tableOverflowBanner.font = AppTheme.futuraDemi(14)
        tableOverflowBanner.textColor = .white
        tableOverflowBanner.textAlignment = .center
        tableOverflowBanner.numberOfLines = 2
        tableOverflowBanner.backgroundColor = UIColor.systemRed.withAlphaComponent(0.94)
        tableOverflowBanner.layer.cornerRadius = 14
        tableOverflowBanner.layer.cornerCurve = .continuous
        tableOverflowBanner.clipsToBounds = true
        tableOverflowBanner.isHidden = true
        tableOverflowBanner.alpha = 0
        tableOverflowBanner.isUserInteractionEnabled = false
        addSubview(tableOverflowBanner)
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
        pinch.isEnabled = false // UIScrollView owns finger pan/zoom in V79.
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
            // V93: Never latch `pencilOnAccessory` during an active canvas stroke (e.g. dragging
            // the Eraser from paper over Bar 3 and back onto paper); `overControls` already hides
            // the preview while physically over Bar 3 and restores it immediately back on paper!
            if self.activePencil != nil {
                self.pencilOnAccessory = false
            } else if contacting && !self.pencilOnAccessory && !self.floatingBar.isHidden &&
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
        // V88 (#13): Accept drag-and-drop images from other iPadOS apps in Multitasking.
        addInteraction(UIDropInteraction(delegate: self))
        legacyFeedback.prepare()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.applyTheme()
            view.setNeedsDisplay()
        }
        bringSubviewToFront(hoverOverlay)
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelInkTileBake() }
        // Always rasterize the vector page at the actual Retina screen scale.
        contentScaleFactor = window?.screen.scale ?? UIScreen.main.scale
        previewOverlay.contentScaleFactor = contentScaleFactor
        hoverOverlay.contentScaleFactor = contentScaleFactor
        laserOverlay.contentScaleFactor = contentScaleFactor
        if pageSize.width > 0 && inkLayerCount < 0 { rebuildInkLayers() }
        setNeedsDisplay()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        inkTileBakeLink?.invalidate()
        diagnosticDisplayLink?.invalidate()
        spring?.invalidate()
        hoverExpiry?.invalidate()
        holdTimer?.invalidate()
        fingerHoldTimer?.invalidate()
        copyTimer?.invalidate()
        laserExpiry?.invalidate()
    }

    private func applyTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        fingerScrollContent.layer.shadowOpacity = dark ? 0.55 : 0.21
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
        squeezeRing.refreshAppearance()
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
        if preparedTool == .text && kind != .text {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        // V92: Switching away from `.text` to any other prepared tool expires the Red Pin!
        if kind != .text && (isTextToolPinned || returnToTextToolWhenCleared) {
            isTextToolPinned = false
            returnToTextToolWhenCleared = false
            refreshTextDock()
        }
        if kind == .text && preparedTool != .text {
            if let prevPrepared = preparedTool, !prevPrepared.isTransientPanel {
                preparedBeforeTextTool = prevPrepared
            } else {
                preparedBeforeTextTool = nil
            }
            toolBeforeTextTool = preparedTool == nil ? tool : lastNonEraserTool
        }
        // V99 (#5): Transient panel tools (`Objekte`, `Bilder`, `Tabelle`) ignore each other
        // mutually when remembering the previously active tool.
        if kind.isTransientPanel && preparedTool?.isTransientPanel != true {
            preparedBeforePreparedPanel = preparedTool
            toolBeforePreparedPanel = tool
        }
        if userInitiated { buttonFeedback(button, wasPencil: button.wasPressedByPencil) }
        closePenPanel(animated: false)
        if preparedTool == kind {
            if kind.isTransientPanel {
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
                laserChevron.isHidden = false
                laserChevron.alpha = 1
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
        selectedTileEpoch &+= 1
        let tileEpoch = selectedTileEpoch
        let lassoWasVisible = comingFromLasso || (!lassoChevron.isHidden && lassoChevron.alpha > 0.01)
        let laserWasVisible = !laserChevron.isHidden && laserChevron.alpha > 0.01
        let laserWillShow = kind == .laser
        animatingSelectedTile = true
        animatingLassoWidth = false
        animatingLaserWidth = false
        animatingToolRow = false
        refreshSelection()
        layoutIfNeeded()
        let destination = button.frame.insetBy(dx: 1, dy: 1)
        let rowTarget = captureToolRow(presentation: false)
        animateToolRow(from: rowStart, to: rowTarget)
        lassoChevron.layer.removeAllAnimations()
        laserChevron.layer.removeAllAnimations()
        lassoChevron.transform = .identity
        laserChevron.transform = .identity
        lassoChevron.isHidden = !lassoWasVisible
        lassoChevron.alpha = lassoWasVisible ? 1 : 0
        laserChevron.isHidden = !(laserWasVisible || laserWillShow)
        laserChevron.alpha = laserWasVisible ? 1 : 0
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
            self.laserChevron.alpha = laserWillShow ? 1 : 0
        } completion: { _ in
            guard self.selectedTileEpoch == tileEpoch else { return }
            self.animatingSelectedTile = false
            self.syncToolChevrons()
            self.setNeedsLayout()
        }
        updateHoverCursor()
        if kind.isTransientPanel { showPreparedPanel(kind) }
        // Laser type selection lives in the Bar-2 window; no Laser Bar 3.
    }

    /// V85 (#3): Single debounced Apple Pencil / haptic emitter for all canvas
    /// snapping & shape-recognition events so back-to-back snaps (e.g. straight-
    /// line recognition immediately followed by 90° snap) never double-buzz.
    private func emitCanvasSnapFeedback(at location: CGPoint,
                                        pathCompleted: Bool = false,
                                        isPencil: Bool = true,
                                        minInterval: TimeInterval = 0.28) {
        let now = CACurrentMediaTime()
        guard now - lastCanvasSnapFeedbackTime >= minInterval else { return }
        lastCanvasSnapFeedbackTime = now
        if isPencil {
            if #available(iOS 17.5, *) {
                if pathCompleted {
                    canvasFeedback.pathCompleted(at: location)
                } else {
                    canvasFeedback.alignmentOccurred(at: location)
                }
                canvasFeedback.prepare()
            } else {
                shapeFeedback.impactOccurred()
                shapeFeedback.prepare()
            }
        } else {
            legacyFeedback.selectionChanged()
            legacyFeedback.prepare()
        }
    }

    private func layoutPreparedPanel() {
        guard let kind = preparedPanelKind,
              let opener = preparedButtons.first(where: { $0.0 == kind })?.1 else { return }
        let anchor = opener.convert(opener.bounds, to: self)
        let width: CGFloat
        let height: CGFloat
        if kind == .images {
            width = min(364, bounds.width - 24)
            let gridH = ImagePickerGridView.preferredGridHeight(forContentWidth: width)
            let maxH = max(240, bounds.height - safeAreaInsets.bottom - anchor.maxY - 24)
            height = min(maxH, 68 + gridH + 12)
        } else if kind == .stickers {
            // V98 (#13): Slightly taller window for "Objekte" (header + category label + 3-col grid + bottom category bar).
            width = min(382, bounds.width - 24)
            let maxH = max(320, bounds.height - safeAreaInsets.bottom - anchor.maxY - 24)
            height = min(maxH, 504)
        } else {
            let side = min(360, bounds.width - 24, bounds.height - 92)
            width = side
            height = min(320, side)
        }
        let below = anchor.maxY + height + 12 <= bounds.height - safeAreaInsets.bottom
        let x = min(max(workspaceLeft + 12, anchor.midX - width / 2), bounds.width - width - 12)
        let y = below ? anchor.maxY + 8 : max(12, anchor.minY - height - 8)
        preparedPanel.frame = CGRect(x: x, y: y, width: width, height: height)
        preparedPanel.pointerEdge = below ? .top : .bottom
        preparedPanel.pointerX = anchor.midX - x
        let bodyHeight = max(1, height - 12)
        preparedPanel.contentView.contentSize = CGSize(width: width, height: bodyHeight)
        let top: CGFloat = below ? 12 : 0
        if kind == .images {
            let inSettings = showingImageSettings
            let btnSide: CGFloat = 42
            let btnY = top + 14
            let gap: CGFloat = 8
            preparedPanelClose.frame = CGRect(x: width - 16 - btnSide, y: btnY,
                                              width: btnSide, height: btnSide)
            preparedPanelSettings.frame = CGRect(x: preparedPanelClose.frame.minX - gap - btnSide,
                                                 y: btnY, width: btnSide, height: btnSide)
            preparedPanelAdd.frame = CGRect(x: preparedPanelSettings.frame.minX - gap - btnSide,
                                            y: btnY, width: btnSide, height: btnSide)
            preparedPanelBack.frame = CGRect(x: 16, y: btnY, width: btnSide, height: btnSide)
            preparedPanelAdd.isHidden = inSettings
            preparedPanelSettings.isHidden = inSettings
            preparedPanelBack.isHidden = !inSettings
            preparedPanelTitle.textAlignment = .left
            let titleX: CGFloat = inSettings ? (preparedPanelBack.frame.maxX + 10) : 22
            let titleRight: CGFloat = inSettings
                ? (preparedPanelClose.frame.minX - 8)
                : (preparedPanelAdd.frame.minX - 8)
            preparedPanelTitle.frame = CGRect(x: titleX, y: top + 15,
                                              width: max(40, titleRight - titleX), height: 40)
            let contentTop = top + 66
            let contentFrame = CGRect(x: 0, y: contentTop,
                                      width: width,
                                      height: max(40, height - contentTop - (below ? 4 : 16)))
            imagePickerGrid.frame = contentFrame
            imageSettingsView.frame = contentFrame
            imagePickerGrid.isHidden = inSettings
            imageSettingsView.isHidden = !inSettings
            objectsBrowserView.isHidden = true
            objectsSettingsView.isHidden = true
        } else if kind == .stickers {
            // V98 (#13): Top-left Liquid Glass Settings (or Back in Settings), centered title, top-right Close.
            let inSettings = showingObjectsSettings
            let btnSide: CGFloat = 42
            let btnY = top + 12
            preparedPanelSettings.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
            preparedPanelBack.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
            preparedPanelClose.frame = CGRect(x: width - 14 - btnSide, y: btnY,
                                              width: btnSide, height: btnSide)
            preparedPanelAdd.isHidden = true
            preparedPanelSettings.isHidden = inSettings
            preparedPanelBack.isHidden = !inSettings
            preparedPanelTitle.textAlignment = .center
            let titleLeft = preparedPanelSettings.frame.maxX + 8
            let titleRight = preparedPanelClose.frame.minX - 8
            preparedPanelTitle.frame = CGRect(x: titleLeft, y: top + 13,
                                              width: max(60, titleRight - titleLeft), height: 40)
            let contentTop = top + 62
            let contentFrame = CGRect(x: 0, y: contentTop,
                                      width: width,
                                      height: max(60, height - contentTop - (below ? 0 : 12)))
            objectsBrowserView.frame = contentFrame
            objectsSettingsView.frame = contentFrame
            objectsBrowserView.isHidden = inSettings
            objectsSettingsView.isHidden = !inSettings
            imagePickerGrid.isHidden = true
            imageSettingsView.isHidden = true
        } else {
            preparedPanelTitle.textAlignment = .left
            preparedPanelTitle.frame = CGRect(x: 24, y: top + 17,
                                              width: width - 100, height: 40)
            preparedPanelClose.frame = CGRect(x: width - 70, y: top + 9,
                                              width: 54, height: 54)
            preparedPanelAdd.isHidden = true
            preparedPanelSettings.isHidden = true
            preparedPanelBack.isHidden = true
            imagePickerGrid.isHidden = true
            imageSettingsView.isHidden = true
            objectsBrowserView.isHidden = true
            objectsSettingsView.isHidden = true
        }
    }

    private func showPreparedPanel(_ kind: PreparedTool) {
        preparedPanelKind = kind
        showingImageSettings = false
        showingObjectsSettings = false
        updateHoverCursor()
        preparedPanelTitle.text = kind.title
        // V100 (#5): Proportionally sized icons inside compact 42×42 Liquid Glass buttons.
        preparedPanelClose.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        preparedPanelBack.setSymbol(name: "chevron.left", pointSize: 14.0, weight: .semibold)
        if kind == .images {
            preparedPanelSettings.accessibilityLabel = "Bild-Einstellungen"
            refreshImageAddMenu()
        } else if kind == .stickers {
            preparedPanelSettings.accessibilityLabel = "Objekte-Einstellungen"
            objectsSettingsView.presenterViewController = hostViewController ?? window?.rootViewController
        }
        preparedPanel.layer.removeAllAnimations()
        preparedPanel.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        preparedPanel.transform = .identity
        layoutPreparedPanel()
        if kind == .images {
            // V87 (#12): Always reload recent photos & reset scroll position to top.
            imagePickerGrid.prepareForPresentation()
        } else if kind == .stickers {
            // V98 (#13): Always open on pinned "Zuletzt" category first.
            objectsBrowserView.prepareForPresentation()
            objectsSettingsView.reload()
        }
        preparedPanel.alpha = 0
        preparedPanel.isHidden = false
        preparedPanel.isUserInteractionEnabled = true
        bringSubviewToFront(preparedPanel)
        bringSubviewToFront(hoverOverlay)
        preparedPanel.pinAnimationToPointer()
        preparedPanel.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.preparedPanel.alpha = 1
            self.preparedPanel.transform = .identity
        }
    }

    /// V87 (#10) / V98 (#12): Restores the previously active tool when the Images,
    /// Objects, or Table window is dismissed without inserting.
    private func restoreToolAfterPreparedPanel() {
        guard preparedTool?.isTransientPanel == true else { return }
        if let previous = preparedBeforePreparedPanel, !previous.isTransientPanel,
           let button = preparedButtons.first(where: { $0.0 == previous })?.1 {
            selectPrepared(previous, from: button, userInitiated: false)
        } else {
            select(toolBeforePreparedPanel)
        }
    }

    /// V87 (#8): Computes a comfortable vertical insertion anchor centered where
    /// the Images window body sits (using `frame.midX/midY`, NOT `center`, which
    /// `pinAnimationToPointer()` shifts up to the top pointer right under Bar 2).
    private func imageInsertionAnchorScreenPoint() -> CGPoint {
        let panelFrame = preparedPanel.frame
        let rawX = panelFrame.width > 40 ? panelFrame.midX : bounds.midX
        let rawY = panelFrame.height > 40 ? panelFrame.midY : canvasRect.midY
        let minY = canvasRect.minY + min(140, canvasRect.height * 0.25)
        let maxY = canvasRect.maxY - min(110, canvasRect.height * 0.18)
        let clampedY = max(minY, min(maxY, rawY))
        let clampedX = max(canvasRect.minX + 40, min(canvasRect.maxX - 40, rawX))
        return CGPoint(x: clampedX, y: clampedY)
    }

    /// Bar-3 edits and history changes must not leave stale windows open.
    /// The settings panel itself stays open while its own controls are used.
    private func dismissBar3Windows(keepPenPanel: Bool = false) {
        if !keepPenPanel { closePenPanel(animated: true) }
        if openPopover != nil { closePopover(animated: true) }
        if preparedPanelKind != nil { closePreparedPanel(restoreTool: false) }
    }

    private func closePreparedPanel(restoreTool: Bool) {
        guard let kind = preparedPanelKind else { return }
        preparedPanelKind = nil
        showingImageSettings = false
        showingObjectsSettings = false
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
            restoreToolAfterPreparedPanel()
        }
    }

    @objc private func closePreparedPanelButton(_ sender: GlassCloseButton) {
        closePreparedPanel(restoreTool: true)
    }

    private func animateImagePanelTransition(toSettings: Bool) {
        let outgoing: UIView = toSettings ? imagePickerGrid : imageSettingsView
        let incoming: UIView = toSettings ? imageSettingsView : imagePickerGrid
        let shift: CGFloat = max(240, preparedPanel.contentView.bounds.width) * (toSettings ? 1 : -1)

        showingImageSettings = toSettings
        preparedPanelTitle.text = toSettings ? "Einstellungen" : "Bilder"
        if toSettings { refreshLockedImagesSettingsList() }
        layoutPreparedPanel()

        // V89: Real-view smooth horizontal slide matching Pen Settings / Pen Palette
        // (0.36s .curveEaseInOut, no snapshot glitch or alpha flash).
        outgoing.layer.removeAllAnimations()
        incoming.layer.removeAllAnimations()
        outgoing.isHidden = false
        outgoing.alpha = 1
        outgoing.transform = .identity
        incoming.isHidden = false
        incoming.alpha = 1
        incoming.transform = CGAffineTransform(translationX: shift, y: 0)

        UIView.animate(withDuration: 0.36, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
            incoming.transform = .identity
        } completion: { _ in
            outgoing.isHidden = true
            outgoing.transform = .identity
            incoming.transform = .identity
        }
    }

    private func animateObjectsPanelTransition(toSettings: Bool) {
        let outgoing: UIView = toSettings ? objectsBrowserView : objectsSettingsView
        let incoming: UIView = toSettings ? objectsSettingsView : objectsBrowserView
        let shift: CGFloat = max(240, preparedPanel.contentView.bounds.width) * (toSettings ? 1 : -1)

        showingObjectsSettings = toSettings
        preparedPanelTitle.text = toSettings ? "Einstellungen" : "Objekte"
        if toSettings {
            objectsSettingsView.presenterViewController = hostViewController ?? window?.rootViewController
            objectsSettingsView.reload()
        }
        layoutPreparedPanel()

        outgoing.layer.removeAllAnimations()
        incoming.layer.removeAllAnimations()
        outgoing.isHidden = false
        outgoing.alpha = 1
        outgoing.transform = .identity
        incoming.isHidden = false
        incoming.alpha = 1
        incoming.transform = CGAffineTransform(translationX: shift, y: 0)

        UIView.animate(withDuration: 0.34, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
            incoming.transform = .identity
        } completion: { _ in
            outgoing.isHidden = true
            outgoing.transform = .identity
            incoming.transform = .identity
        }
    }

    @objc private func openImageToolSettingsButton(_ sender: GlassIconButton) {
        if preparedPanelKind == .images && !showingImageSettings {
            animateImagePanelTransition(toSettings: true)
        } else if preparedPanelKind == .stickers && !showingObjectsSettings {
            animateObjectsPanelTransition(toSettings: true)
        }
    }

    @objc private func backFromImageToolSettingsButton(_ sender: GlassBackButton) {
        if preparedPanelKind == .images && showingImageSettings {
            animateImagePanelTransition(toSettings: false)
        } else if preparedPanelKind == .stickers && showingObjectsSettings {
            animateObjectsPanelTransition(toSettings: false)
        }
    }

    private func refreshLockedImagesSettingsList() {
        let locked = page.strokes.filter { $0.isImage && $0.isLocked }
        imageSettingsView.reload(lockedStrokes: locked)
    }

    private func scaledMenuAsset(_ name: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: name, in: .module, compatibleWith: traitCollection) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol)
    }

    private func refreshImageAddMenu() {
        var actions: [UIAction] = [
            UIAction(title: "Fotos",
                     image: scaledMenuAsset("B03ImageGreen", fallbackSymbol: "photo.on.rectangle")) { [weak self] _ in
                self?.openSystemPhotoPicker()
            },
            UIAction(title: "Kamera",
                     image: scaledMenuAsset("B03CameraGreen", fallbackSymbol: "camera")) { [weak self] _ in
                self?.openSystemCamera()
            },
            UIAction(title: "Dokument scannen",
                     image: scaledMenuAsset("B03ScanDocumentGreen", fallbackSymbol: "doc.viewfinder")) { [weak self] _ in
                self?.openDocumentScanner()
            },
            UIAction(title: "Dateien",
                     image: scaledMenuAsset("B03FileGreen", fallbackSymbol: "folder")) { [weak self] _ in
                self?.openFilesImagePicker()
            }
        ]
        #if canImport(ImagePlayground)
        if #available(iOS 18.2, *), ImagePlaygroundViewController.isAvailable {
            let icon = scaledMenuAsset("B03AIImagePlaygroundGreen", fallbackSymbol: "sparkles")
            actions.append(UIAction(title: "Playground", image: icon) { [weak self] _ in
                self?.openImagePlayground()
            })
        }
        #endif
        preparedPanelAdd.menu = UIMenu(title: "", children: actions)
        preparedPanelAdd.showsMenuAsPrimaryAction = true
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
                        pencilGesture: Bool = false, keepActiveTextEdit: Bool = false) {
        guard scrubOriginal == nil else { return }
        if editingTextStrokeID != nil && !keepActiveTextEdit {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        // V92: Manually switching to any drawing/eraser/lasso tool outside the active
        // text creation flow expires the ephemeral Red Pin immediately.
        if !keepActiveTextEdit && (isTextToolPinned || returnToTextToolWhenCleared) {
            isTextToolPinned = false
            returnToTextToolWhenCleared = false
            refreshTextDock()
        }
        closePreparedPanel(restoreTool: false)
        let fromPencil = pencilGesture || button?.wasPressedByPencil == true
        let oldPrepared = preparedTool
        let comingFromPrepared = oldPrepared != nil
        let comingFromLaser = oldPrepared == .laser && newTool == .lasso
        let comingFromImageOrObject =
            (oldPrepared == .images || oldPrepared == .stickers) && newTool == .lasso
        let returningToLasso = comingFromLaser || comingFromImageOrObject
        let rowStart = captureToolRow()
        let previousInk = oldPrepared == nil && tool != .eraser && tool != .lasso ? tool : nil
        if newTool == .eraser {
            if let prevPrepared = oldPrepared {
                previousToolBeforeEraser = .prepared(prevPrepared)
            } else if tool != .eraser {
                previousToolBeforeEraser = .drawing(tool)
            }
        }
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
        let barWasVisibleBeforeSwitch = !floatingBar.isHidden && !floatingHidden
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
        // V91 (#5): Switching from ANY prepared tool (Text, Objects, Images,
        // Shapes, Sticky Note, Laser) to a Pen tool must NEVER be treated as
        // pen-to-pen — always restore the slide-in-from-edge Bar 3 animation!
        let penToPen = !comingFromPrepared && tool != .lasso && tool != .eraser &&
            newTool != .lasso && newTool != .eraser
        let hadVisiblePreviousBar = barWasVisibleBeforeSwitch &&
            (!comingFromPrepared || oldPrepared?.hasEmptyDock == true)
        let previous = (tool == .lasso || penToPen || !hadVisiblePreviousBar) ? nil :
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
        selectedTileEpoch &+= 1
        let tileEpoch = selectedTileEpoch
        let lassoWasVisible = !lassoChevron.isHidden && lassoChevron.alpha > 0.01
        let laserWasVisible = comingFromLaser || (!laserChevron.isHidden && laserChevron.alpha > 0.01)
        let lassoWillShow = returningToLasso || newTool == .lasso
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
        lassoChevron.layer.removeAllAnimations()
        laserChevron.layer.removeAllAnimations()
        lassoChevron.transform = .identity
        laserChevron.transform = .identity
        lassoChevron.isHidden = !(lassoWillShow || lassoWasVisible)
        lassoChevron.alpha = lassoWasVisible ? 1 : 0
        laserChevron.isHidden = !laserWasVisible
        laserChevron.alpha = laserWasVisible ? 1 : 0
        selectedTile.frame = previousTileFrame
        selectedTile.alpha = 1
        selectedTile.transform = .identity
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.selectedTile.frame = tileTarget
            self.selectedTile.alpha = 1
            self.selectedTile.transform = .identity
            self.lassoChevron.alpha = lassoWillShow ? 1 : 0
            self.laserChevron.alpha = 0
        } completion: { _ in
            guard self.selectedTileEpoch == tileEpoch else { return }
            self.animatingSelectedTile = false
            self.syncToolChevrons()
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
        preparedPanelBack.addTarget(self, action: #selector(backFromImageToolSettingsButton), for: .touchUpInside)
        preparedPanelBack.isHidden = true
        preparedPanel.contentView.addSubview(preparedPanelBack)
        preparedPanelAdd.isHidden = true
        preparedPanel.contentView.addSubview(preparedPanelAdd)
        preparedPanelSettings.addTarget(self, action: #selector(openImageToolSettingsButton), for: .touchUpInside)
        preparedPanelSettings.isHidden = true
        preparedPanel.contentView.addSubview(preparedPanelSettings)
        imagePickerGrid.isHidden = true
        imagePickerGrid.onSelectImage = { [weak self] image in
            guard let self else { return }
            let anchorScreen = self.imageInsertionAnchorScreenPoint()
            self.closePreparedPanel(restoreTool: false)
            self.insertCanvasImage(image, atScreenPoint: anchorScreen)
        }
        imagePickerGrid.onOpenSystemPicker = { [weak self] in
            self?.openSystemPhotoPicker()
        }
        preparedPanel.contentView.addSubview(imagePickerGrid)
        imageSettingsView.isHidden = true
        imageSettingsView.onUnlock = { [weak self] strokeID in
            self?.unlockLockedImage(withID: strokeID)
        }
        imageSettingsView.onUnlockAll = { [weak self] in
            self?.unlockAllLockedImages()
        }
        preparedPanel.contentView.addSubview(imageSettingsView)
        // V98 (#13): Objekte browser & settings subpage inside preparedPanel.
        objectsBrowserView.isHidden = true
        objectsBrowserView.onInteractionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        objectsBrowserView.onSelectObject = { [weak self] object in
            self?.insertSavedObject(object)
        }
        preparedPanel.contentView.addSubview(objectsBrowserView)
        objectsSettingsView.isHidden = true
        objectsSettingsView.onInteractionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        preparedPanel.contentView.addSubview(objectsSettingsView)
        preparedPanel.isHidden = true
        addSubview(preparedPanel)
        squeezeRing.isHidden = true
        squeezeRing.onToggleTimer = { [weak self] wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.toggleTimerBar(animated: true)
        }
        squeezeRing.onUndo = { [weak self] wasPencil in
            guard let self, !self.undoStack.isEmpty else { return }
            if wasPencil, #available(iOS 17.5, *) {
                let pt = self.squeezeRing.convert(CGPoint(x: self.squeezeRing.bounds.midX,
                                                          y: self.squeezeRing.bounds.midY), to: self)
                self.canvasFeedback.alignmentOccurred(at: pt)
            } else {
                self.legacyFeedback.selectionChanged()
            }
            self.performUndo(steps: 1)
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectTool = { [weak self] squeezeTool, wasPencil in
            guard let self else { return }
            if wasPencil, #available(iOS 17.5, *) {
                let pt = self.squeezeRing.convert(CGPoint(x: self.squeezeRing.bounds.midX,
                                                          y: self.squeezeRing.bounds.midY), to: self)
                self.canvasFeedback.alignmentOccurred(at: pt)
            } else {
                self.legacyFeedback.selectionChanged()
            }
            switch squeezeTool {
            case .lasso:
                self.select(.lasso, pencilGesture: wasPencil)
            case .mainPen:
                self.select(.fineliner, pencilGesture: wasPencil)
            case .highlighter:
                self.select(.highlighter, pencilGesture: wasPencil)
            case .pencil:
                self.select(.pencil, pencilGesture: wasPencil)
            case .tape:
                self.select(.tape, pencilGesture: wasPencil)
            case .drawShape:
                self.select(.drawShape, pencilGesture: wasPencil)
            case .eraser:
                self.select(.eraser, pencilGesture: wasPencil)
            case .text:
                self.activatePreparedFromSqueeze(.text)
            case .stickers:
                self.activatePreparedFromSqueeze(.stickers)
                self.hideSqueezeRing()
            case .images:
                self.activatePreparedFromSqueeze(.images)
                self.hideSqueezeRing()
            case .table:
                self.activatePreparedFromSqueeze(.table)
            case .timer:
                self.toggleTimerBar(animated: true)
            case .forms:
                self.activatePreparedFromSqueeze(.forms)
            case .note:
                self.activatePreparedFromSqueeze(.note)
            case .laser:
                self.activatePreparedFromSqueeze(.laser)
            }
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectLassoMode = { [weak self] mode, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.lassoMode = mode
            UserDefaults.standard.set(self.lassoMode.rawValue, forKey: "goodnotes.lassoMode")
            self.lassoModeChoices.forEach { $0.setSelected($0.mode == self.lassoMode) }
            self.updateLassoIcon()
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectLaserPointMode = { [weak self] isPoint, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.laserPointMode = isPoint
            UserDefaults.standard.set(self.laserPointMode, forKey: "goodnotes.laserPointMode")
            for (index, button) in self.laserChoices.enumerated() {
                button.isSelectedMode = (index == 0) == self.laserPointMode
                button.setTitleColor(button.isSelectedMode ? .white : AppTheme.ink, for: .normal)
            }
            self.laserOverlay.pointMode = self.laserPointMode
            self.laserOverlay.setNeedsDisplay()
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectPenSize = { [weak self] index, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            let family = self.activePenFamily
            self.penSettings.edit(family) { options in
                guard options.sizes.indices.contains(index) else { return }
                options.activeSize = index
            }
            self.refreshPenUI()
            self.dismissBar3Windows()
        }
        squeezeRing.onSelectPenColor = { [weak self] index, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            let family = self.activePenFamily
            self.penSettings.edit(family) { options in
                guard options.colors.indices.contains(index) else { return }
                options.activeColor = index
            }
            self.refreshPenUI()
            self.dismissBar3Windows()
        }
        squeezeRing.onSelectNoteColor = { [weak self] index, wasPencil in
            guard let self, NoteColorDock.colors.indices.contains(index) else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.noteDock.selectedIndex = index
            UserDefaults.standard.set(index, forKey: "goodnotes.noteColorIndex")
            self.syncSqueezeRingState()
        }
        squeezeRing.onMoveHintRequested = { [weak self] source in
            self?.showSqueezeMoveHint(from: source)
        }
        squeezeRing.onMoveDragBegan = { [weak self] _ in
            guard let self else { return }
            self.dismissSqueezeMoveHint()
            self.isSqueezeMoveDragging = true
            self.fingerScrollView.setContentOffset(self.fingerScrollView.contentOffset, animated: false)
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.alpha = 0
            }
        }
        squeezeRing.onMoveDragChanged = { [weak self] delta, _ in
            self?.panCanvasForSqueezeMove(delta: delta)
        }
        squeezeRing.onMoveDragEnded = { [weak self] windowPoint in
            guard let self else { return }
            self.isSqueezeMoveDragging = false
            self.adoptFingerScrollViewState(self.fingerScrollView, allowsHighResolutionRefresh: true)
            let ptInSelf = self.convert(windowPoint, from: nil)
            self.squeezeRing.setActiveOuterBar(.blitz, animated: false)
            self.positionSqueezeRingWithMoveButton(at: ptInSelf)
            self.squeezeRing.setNeedsLayout()
            self.squeezeRing.layoutIfNeeded()
            self.bringSubviewToFront(self.squeezeRing)
            self.bringSubviewToFront(self.hoverOverlay)
            UIView.animate(withDuration: 0.15, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.alpha = 1
            }
        }
        squeezeRing.onMoveDragCancelled = { [weak self] in
            guard let self else { return }
            self.isSqueezeMoveDragging = false
            self.adoptFingerScrollViewState(self.fingerScrollView, allowsHighResolutionRefresh: true)
            UIView.animate(withDuration: 0.15, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.alpha = 1
            }
        }
        squeezeRing.onSelectEraserSize = { [weak self] idx, wasPencil in
            guard let self, (0..<3).contains(idx) else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.eraserSizeIndex = idx
            UserDefaults.standard.set(idx, forKey: PreferenceKey.eraserSize)
            self.sizeButtons.forEach { $0.isSelectedSize = $0.index == idx }
            self.dismissBar3Windows()
            self.updateHoverCursor()
            self.syncSqueezeRingState()
        }
        squeezeRing.onHistoryScrubBegan = { [weak self] isRedo in
            self?.beginSqueezeHistoryScrub(isRedo: isRedo)
        }
        squeezeRing.onHistoryScrubChanged = { [weak self] step, isRedo in
            self?.updateSqueezeHistoryScrub(step: step, isRedo: isRedo)
        }
        squeezeRing.onHistoryScrubEnded = { [weak self] cancelled in
            self?.endSqueezeHistoryScrub(cancelled: cancelled)
        }
        squeezeRing.onGeometryChanged = { [weak self] animated in
            self?.clampSqueezeRingToWindowBounds(animated: animated)
        }
        syncSqueezeRingState()
        addSubview(squeezeRing)

        // V96 (#11): Slide-in Pages sidebar positioned beneath Bar 1 & Bar 2.
        pagesSidebar.isHidden = true
        pagesSidebar.onClose = { [weak self] in
            self?.setSidebarOpen(false, animated: true)
        }
        pagesSidebar.onInteraction = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        insertSubview(pagesSidebar, belowSubview: barContainer)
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

    private func updateEraserFilterLockState() {
        let rows: [(PencilSwitch, UILabel, UIImageView)] = [
            (filterSwitch, filterLabel, filterIcon),
            (extraEraserSwitches[0], extraEraserLabels[0], extraEraserIcons[0]),
            (extraEraserSwitches[1], extraEraserLabels[1], extraEraserIcons[1]),
            (extraEraserSwitches[2], extraEraserLabels[2], extraEraserIcons[2])
        ]
        var states = [includeFineliner, extraEraserFilters[0], extraEraserFilters[1], extraEraserFilters[2]]
        // Safety net: never allow all Eraser filters to be disabled simultaneously.
        if !states.contains(true) {
            includeFineliner = true
            filterSwitch.isOn = true
            UserDefaults.standard.set(true, forKey: PreferenceKey.includePen)
            states[0] = true
        }
        let enabledCount = states.filter { $0 }.count
        for (idx, (toggle, label, icon)) in rows.enumerated() {
            let lockLast = (enabledCount == 1 && states[idx])
            toggle.isEnabled = !lockLast
            label.alpha = lockLast ? 0.50 : 1.0
            icon.alpha = lockLast ? 0.50 : 1.0
        }
    }

    private func updateLassoFilterLockState() {
        let rows: [(PencilSwitch, UILabel, UIImageView)] = [
            (lassoFilterSwitch, lassoFilterLabel, lassoFilterIcon),
            (extraLassoSwitches[0], extraLassoLabels[0], extraLassoIcons[0]),
            (extraLassoSwitches[1], extraLassoLabels[1], extraLassoIcons[1]),
            (extraLassoSwitches[2], extraLassoLabels[2], extraLassoIcons[2]),
            (noteLassoSwitch, noteLassoLabel, noteLassoIcon),
            (imageLassoSwitch, imageLassoLabel, imageLassoIcon),
            (textLassoSwitch, textLassoLabel, textLassoIcon)
        ]
        var states = [
            lassoIncludePen,
            extraLassoFilters[0], extraLassoFilters[1], extraLassoFilters[2],
            lassoIncludeNotes, lassoIncludeImages, lassoIncludeText
        ]
        // Safety net: never allow all Lasso filters to be disabled simultaneously.
        if !states.contains(true) {
            lassoIncludePen = true
            lassoFilterSwitch.isOn = true
            UserDefaults.standard.set(true, forKey: "goodnotes.lassoIncludePen")
            states[0] = true
        }
        let enabledCount = states.filter { $0 }.count
        for (idx, (toggle, label, icon)) in rows.enumerated() {
            let lockLast = (enabledCount == 1 && states[idx])
            toggle.isEnabled = !lockLast
            label.alpha = lockLast ? 0.50 : 1.0
            icon.alpha = lockLast ? 0.50 : 1.0
        }
    }

    @objc private func changePenFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        includeFineliner = sender.isOn
        UserDefaults.standard.set(includeFineliner, forKey: PreferenceKey.includePen)
        UserDefaults.standard.removeObject(forKey: PreferenceKey.protectPen)
        updateEraserFilterLockState()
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
            self.updateEraserFilterLockState()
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
        // V88 (#8): Lasso "Bilder" filter toggle.
        imageLassoLabel.text = "Bilder"
        imageLassoLabel.font = AppTheme.futuraDemi(15)
        imageLassoLabel.textColor = AppTheme.ink
        imageLassoIcon.image = UIImage(named: "BWImagesColor", in: .module, compatibleWith: nil)
            ?? UIImage(systemName: "photo")
        imageLassoIcon.tintColor = AppTheme.selected
        imageLassoIcon.contentMode = .scaleAspectFit
        imageLassoIcon.isUserInteractionEnabled = false
        imageLassoSwitch.isOn = lassoIncludeImages
        imageLassoSwitch.onTintColor = .systemGreen
        imageLassoSwitch.accessibilityLabel = "Bilder in Auswahl inbegriffen"
        imageLassoSwitch.addTarget(self, action: #selector(changeImageLassoFilter(_:)),
                                   for: .valueChanged)
        imageLassoRow.backgroundColor = AppTheme.hover
        imageLassoRow.layer.cornerRadius = 10
        imageLassoRow.alpha = 0
        imageLassoRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(imageLassoRow, at: 0)
        for view in [imageLassoLabel, imageLassoIcon, imageLassoSwitch] {
            popover.contentView.addSubview(view)
        }
        // V89: Lasso "Text" filter toggle.
        textLassoLabel.text = "Text"
        textLassoLabel.font = AppTheme.futuraDemi(15)
        textLassoLabel.textColor = AppTheme.ink
        textLassoIcon.image = UIImage(named: "BWTextColor", in: .module, compatibleWith: nil)
            ?? UIImage(systemName: "textformat")
        textLassoIcon.tintColor = AppTheme.selected
        textLassoIcon.contentMode = .scaleAspectFit
        textLassoIcon.isUserInteractionEnabled = false
        textLassoSwitch.isOn = lassoIncludeText
        textLassoSwitch.onTintColor = .systemGreen
        textLassoSwitch.accessibilityLabel = "Text in Auswahl inbegriffen"
        textLassoSwitch.addTarget(self, action: #selector(changeTextLassoFilter(_:)),
                                  for: .valueChanged)
        textLassoRow.backgroundColor = AppTheme.hover
        textLassoRow.layer.cornerRadius = 10
        textLassoRow.alpha = 0
        textLassoRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(textLassoRow, at: 0)
        for view in [textLassoLabel, textLassoIcon, textLassoSwitch] {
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
        updateEraserFilterLockState()
        updateLassoFilterLockState()
    }
    @objc private func changeNoteLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludeNotes = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Notizzettel")
        updateLassoFilterLockState()
    }
    @objc private func changeImageLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludeImages = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Bilder")
        updateLassoFilterLockState()
    }
    @objc private func changeTextLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludeText = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Text")
        updateLassoFilterLockState()
    }
    @objc private func changeExtraLassoFilter(_ sender: PencilSwitch) {
        guard extraLassoFilters.indices.contains(sender.tag) else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        extraLassoFilters[sender.tag] = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey:
            "goodnotes.lassoFilter.\(["Textmarker", "Buntstift", "Tape"][sender.tag])")
        updateLassoFilterLockState()
    }
    @objc private func changeExtraEraserFilter(_ sender: PencilSwitch) {
        guard extraEraserFilters.indices.contains(sender.tag) else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        extraEraserFilters[sender.tag] = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey:
            "goodnotes.eraserFilter.\(["Textmarker", "Buntstift", "Tape"][sender.tag])")
        updateEraserFilterLockState()
    }
    private func filtered(_ stroke: InkStroke, lasso: Bool) -> Bool {
        if stroke.isNote { return lasso && lassoIncludeNotes }
        if stroke.isImage { return lasso && lassoIncludeImages }
        if stroke.isText { return lasso && lassoIncludeText }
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
        let labelSpecs: [(UILabel, String, CGFloat)] = [
            (lassoFilterHeading, "In Auswahl inbegriffen:", 16),
            (lassoFilterLabel, "Stift", 15),
            (lassoRotationLabel, "Apple Pencil Pro Rotation beim Verschieben", 14),
            (lassoCloseLoopLabel, "Während dem Umkreisen den Kreis schon schließen", 13),
            (lassoColorLabel, "Farbe des Lassos", 15),
            (lassoRotationExplanation,
             "Diese Funktion kannst du nur benutzen, wenn du einen Apple Pencil Pro besitzt. Drehe deinen Stift um die eigene Achse, während du etwas ausgewählt hast, um die Auswahl gleichzeitig beim verschieben zu drehen!",
             12)
        ]
        for (label, text, size) in labelSpecs {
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
        syncSqueezeRingState()
    }
    private func updateLassoIcon() { updateToolArtwork() }

    private func updateToolArtwork() {
        // Bar 2 remains light green even in Dark Mode, so idle icons stay
        // black; Bar 3 and the popovers choose their monochrome by surface.
        // V88 (#5): Only highlight Bar 2 main tools when NO prepared tool is active.
        let lightBar = UITraitCollection(userInterfaceStyle: .light)
        let lasso = lassoMode == .freehand ? "BWLasso" : "BWBoxLasso"
        lassoButton.setArtwork(BlattwerkArtwork.image(lasso,
            selected: preparedTool == nil && tool == .lasso, traits: lightBar))
        penButton.accessibilityLabel = preparedTool == nil && tool == .fineliner ?
            "Haupt Stift – Leiste ein- oder ausfahren" : "Haupt Stift auswählen"
        penButton.setArtwork(BlattwerkArtwork.image("BWPen",
            selected: preparedTool == nil && tool != .lasso && tool != .eraser, traits: lightBar))
        eraserButton.setArtwork(BlattwerkArtwork.image("BWEraser",
            selected: preparedTool == nil && tool == .eraser, traits: lightBar))
    }

    private func setLassoIconInsets(selected: Bool) {
        lassoButton.iconTrailingSpace = selected ? 17 : 0
    }
    @objc private func changeLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludePen = sender.isOn
        UserDefaults.standard.set(lassoIncludePen, forKey: "goodnotes.lassoIncludePen")
        updateLassoFilterLockState()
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
            self.lassoIncludeImages = true
            self.imageLassoSwitch.isOn = true
            UserDefaults.standard.removeObject(forKey: "goodnotes.lassoFilter.Bilder")
            self.lassoIncludeText = true
            self.textLassoSwitch.isOn = true
            UserDefaults.standard.removeObject(forKey: "goodnotes.lassoFilter.Text")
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
            self.updateLassoFilterLockState()
            self.updateLassoIcon()
            self.syncSqueezeRingState()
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
        if kind == .controls { updateEraserFilterLockState() }
        if kind == .lasso { updateLassoFilterLockState() }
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
        if !withinLasso {
            popover.layer.removeAllAnimations()
            popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            popover.transform = .identity
        }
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
        // V99 (#9): Always anchor Laser popover specifically to the `.laser` tool button (not `.last!`).
        let source: UIView = isLasso ? lassoButton : kind == .laser
            ? (preparedButtons.first(where: { $0.0 == .laser })?.1 ?? preparedButtons.last!.1)
            : kind == .modes ? modeButton : controlsButton
        let anchor = source.convert(source.bounds, to: self)
        let width: CGFloat = kind == .laser ? 290 : kind == .modes ? 410 : kind == .controls ? 358 : 390
        let desiredHeight: CGFloat = kind == .laser ? 210 : kind == .modes ? 258 : kind == .controls ? 490 :
            kind == .lasso ? 598 : (lassoMode == .freehand ? 440 : 375)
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
            x = min(bounds.width - width - 12, max(workspaceLeft + 12, anchor.maxX + 8))
            y = min(max(12, anchor.midY - height / 2), bounds.height - height - 12)
            pointer = .left
        case .right:
            x = max(workspaceLeft + 12, anchor.minX - width - 8)
            y = min(max(12, anchor.midY - height / 2), bounds.height - height - 12)
            pointer = .right
        case .top, .bottom:
            x = min(max(workspaceLeft + 12, anchor.midX - width / 2), bounds.width - width - 12)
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
            imageLassoRow.frame = CGRect(x: left, y: contentTop + 415,
                width: width - 2 * left - contentRight, height: 39)
            imageLassoIcon.frame = CGRect(x: left + 4, y: contentTop + 419,
                width: 23, height: 25)
            imageLassoLabel.frame = CGRect(x: left + 33, y: contentTop + 418,
                width: 180, height: 29)
            imageLassoSwitch.frame = CGRect(x: width - 76 - contentRight,
                y: contentTop + 418, width: 58, height: 34)
            textLassoRow.frame = CGRect(x: left, y: contentTop + 457,
                width: width - 2 * left - contentRight, height: 39)
            textLassoIcon.frame = CGRect(x: left + 4, y: contentTop + 461,
                width: 23, height: 25)
            textLassoLabel.frame = CGRect(x: left + 33, y: contentTop + 460,
                width: 180, height: 29)
            textLassoSwitch.frame = CGRect(x: width - 76 - contentRight,
                y: contentTop + 460, width: 58, height: 34)
            lassoAdvancedButton.frame = CGRect(x: left, y: contentTop + 517,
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
            popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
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
                self.popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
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
        syncSqueezeRingState()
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
        dismissBar3Windows()
        updateHoverCursor()
        syncSqueezeRingState()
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
            squeezeRing.canUndo = !undoStack.isEmpty
            squeezeRing.undoCount = undoStack.count
            squeezeRing.redoCount = redoStack.count
        }
        undoButton.isEnabled = !undoStack.isEmpty && idle
        redoButton.isEnabled = !redoStack.isEmpty && idle
    }

    private func diagnosticInteractionPath() -> String {
        if draggingFloating { return "BAR-ZIEHEN" }
        if lassoTouch != nil { return "LASSO-\(lassoMode.rawValue.uppercased())" }
        if transformTouch != nil { return "AUSWAHL-TRANSFORM" }
        if activePencil != nil { return "PENCIL-\(tool.rawValue.uppercased())" }
        if recognizerPinching || fingers.count > 1 { return "PINCH" }
        if !fingers.isEmpty { return "PAN" }
        if spring != nil { return "NACHLAUF" }
        return "LEERLAUF"
    }

    private func diagnosticContext() -> String {
        let active: String
        if activePencil != nil { active = tool == .eraser ? "Pencil/Radierer aktiv" : "Pencil/Zeichnen aktiv" }
        else if recognizerPinching || fingers.count > 1 { active = "Pinch aktiv" }
        else if !fingers.isEmpty { active = "Finger/Pan aktiv" }
        else if spring != nil { active = "Nachlauf aktiv" }
        else { active = "Ruhezustand" }
        let toolName = preparedTool?.rawValue ?? tool.rawValue
        let bytesMB = Double(inkTileCacheBytes) / 1_048_576
        var strokeCountsByTool: [String: Int] = [:]
        var sampleCountsByTool: [String: Int] = [:]
        var totalSamples = 0
        for stroke in page.strokes {
            let toolName = stroke.tool.rawValue
            totalSamples += stroke.samples.count
            strokeCountsByTool[toolName, default: 0] += 1
            sampleCountsByTool[toolName, default: 0] += stroke.samples.count
        }
        let sampleValueMiB = Double(totalSamples) * Double(MemoryLayout<StrokeSample>.stride) / 1_048_576
        let perToolCounts = strokeCountsByTool.keys.sorted().map {
            "\($0)=\(strokeCountsByTool[$0] ?? 0) Striche/\(sampleCountsByTool[$0] ?? 0) Samples"
        }.joined(separator: " | ")
        let normalizedViewport = normalizedInkRect(inkViewportReferenceRects(frame: pageFrame).visible)
        let visibleCandidates = normalizedViewport.isNull ? [] : strokes(intersecting: normalizedViewport)
        var visibleStrokeCountsByTool: [String: Int] = [:]
        var visibleSampleCountsByTool: [String: Int] = [:]
        var visibleCandidateSamples = 0
        for stroke in visibleCandidates {
            let toolName = stroke.tool.rawValue
            visibleCandidateSamples += stroke.samples.count
            visibleStrokeCountsByTool[toolName, default: 0] += 1
            visibleSampleCountsByTool[toolName, default: 0] += stroke.samples.count
        }
        let visiblePerToolCounts = visibleStrokeCountsByTool.keys.sorted().map {
            "\($0)=\(visibleStrokeCountsByTool[$0] ?? 0) Striche/\(visibleSampleCountsByTool[$0] ?? 0) Samples"
        }.joined(separator: " | ")
        let viewportDescription: String
        if normalizedViewport.isNull {
            viewportDescription = "Sichtbarer Seitenausschnitt normiert: nicht verfügbar"
        } else {
            viewportDescription = String(format: "Sichtbarer Seitenausschnitt normiert: x=%.3f y=%.3f w=%.3f h=%.3f",
                normalizedViewport.origin.x, normalizedViewport.origin.y,
                normalizedViewport.width, normalizedViewport.height)
        }
        return String(format: "Werkzeug: %@ | Zustand: %@\nStriche: %d | Cache-Präfix: %d\nSamples: %d | Sample-Zahlenwerte≈%.2f MiB (Array-/Modell-Overhead nicht enthalten)\nStriche/Samples je Werkzeug: %@\nSichtbare Raumindex-Kandidaten: %d Striche / %d Samples | je Werkzeug: %@\nZoom: %.2f× | sichtbare Fläche: %.0f × %.0f pt\nTiles: %d | geschätzter Cache: %.1f MiB | Limit: %.0f MiB\nIndex: %d Strich-IDs / %d Rasterzellen\nRenderqualität: %@\n%@",
            toolName, active, page.strokes.count, inkLayerCount, totalSamples, sampleValueMiB,
            perToolCounts.isEmpty ? "keine" : perToolCounts,
            visibleCandidates.count, visibleCandidateSamples,
            visiblePerToolCounts.isEmpty ? "keine" : visiblePerToolCounts,
            zoom, canvasRect.width, canvasRect.height, inkTiles.count, bytesMB,
            Double(inkTileMemoryLimit) / 1_048_576, strokeIndicesByID.count, spatialGrid.count,
            renderQuality.shortDescription, viewportDescription)
    }

    private func updateRenderQuality(_ quality: RenderQualitySettings) {
        guard quality != renderQuality else { return }
        renderQuality = quality
        previewOverlay.renderQuality = quality
        previewOverlay.setNeedsDisplay()
        performanceDiagnostics.updateRenderQuality(quality)
        // Keep the old cached image visible as a correct interim image. The
        // existing idle-frame tile bake replaces at most one stale-quality
        // tile per draw instead of rebuilding the whole viewport on the slider.
        cancelInkTileBake()
        if !diagnosticPanelVisible { setNeedsDisplay(bounds) }
    }

    private func resumeDiagnosticFrameSampling() {
        guard performanceDiagnostics.isRecording, !diagnosticPanelVisible,
              diagnosticDisplayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(sampleDiagnosticFrame(_:)))
        link.add(to: .main, forMode: .common)
        diagnosticDisplayLink = link
        lastDiagnosticFrameTimestamp = nil
    }

    private func pauseDiagnosticFrameSampling() {
        diagnosticDisplayLink?.invalidate()
        diagnosticDisplayLink = nil
        lastDiagnosticFrameTimestamp = nil
    }

    @objc private func sampleDiagnosticFrame(_ link: CADisplayLink) {
        guard performanceDiagnostics.isRecording, !diagnosticPanelVisible,
              UIApplication.shared.applicationState == .active else {
            lastDiagnosticFrameTimestamp = nil
            return
        }
        let timestamp = link.timestamp
        if let previous = lastDiagnosticFrameTimestamp {
            let interval = timestamp - previous
            // Background/suspension gaps are not rendering jank. Normal missed
            // refreshes stay visible in the distribution and slow-event log.
            if interval > 0, interval <= 1 {
                let actual = interval * 1000
                let expected = expectedDiagnosticFrameMilliseconds(for: link)
                performanceDiagnostics.recordFrameInterval(actualMilliseconds: actual,
                    expectedMilliseconds: expected,
                    interactionPath: diagnosticInteractionPath())
            }
        }
        lastDiagnosticFrameTimestamp = timestamp
    }

    private func expectedDiagnosticFrameMilliseconds(for link: CADisplayLink) -> Double {
        // `targetTimestamp - timestamp` is the display link's target refresh
        // interval in seconds. A 0.1-second minimum is 100 ms, not a harmless
        // epsilon, and hid most missed refreshes in the V60 report.
        let targetInterval = link.targetTimestamp - link.timestamp
        if targetInterval.isFinite, targetInterval > 0, targetInterval <= 1 {
            return targetInterval * 1000
        }
        let maximumFPS = max(1, window?.screen.maximumFramesPerSecond ?? 60)
        return 1000 / Double(maximumFPS)
    }

    private func joinConnectedLines() -> Bool {
        guard page.strokes.count >= 2, let newest = page.strokes.last,
              newest.tool == .drawShape || newest.tool == .fineliner,
              let current = newest.shape, current.kind.mergesIntoPolyline else { return false }
        for index in page.strokes.indices.dropLast().reversed() {
            let old = page.strokes[index]
            guard old.tool == newest.tool, old.appearance == newest.appearance,
                  let previous = old.shape, previous.kind.mergesIntoPolyline,
                  let shape = ShapeChains.joining(previous, with: current,
                                                  pageWidth: pageFrame.width) else { continue }
            var combined = InkStroke(tool: old.tool, samples: [], appearance: old.appearance)
            combined.setShape(shape)
            page.strokes.removeLast()
            page.strokes.remove(at: index)
            page.strokes.append(combined)
            return true
        }
        return false
    }

    private func recordCompletedGesture() {
        guard let before = pendingHistoryBefore else { return }
        pendingHistoryBefore = nil
        if tool == .drawShape, let index = page.strokes.indices.last {
            let samples = page.strokes[index].samples
            let recognized = ShapeRecognition.recognize(samples, pageWidth: pageFrame.width)
            let polygon = ShapeChains.contour(samples.map(\.point), pageWidth: pageFrame.width)
            let alignEnabled = penSettings.options(.shape).alignShapes
            let existingAnchors: [CGPoint] = alignEnabled ? page.strokes.dropLast().flatMap { stroke -> [CGPoint] in
                guard stroke.tool == .drawShape || stroke.tool == .fineliner,
                      let shape = stroke.shape, shape.kind.supportsShapeSnapping else { return [] }
                return shape.anchors()
            } : []
            let existingLinePairs: [(CGPoint, CGPoint)] = alignEnabled
                ? existingStraightLinePairs(excludingCurrent: true) : []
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
                recognized?.kind == .line || recognized?.kind == .curve {
                // V88 (#14): Snap silently ONLY on lift — no haptics in Draw Shape.
                page.strokes[index].setShape(ShapeChains.snappingEndpoints(polygon,
                    to: existingAnchors, pageWidth: pageFrame.width,
                    connectedLinePairs: existingLinePairs))
            } else if nearStart, recognized == nil ||
                recognized?.kind == .line || recognized?.kind == .curve {
                // A narrow closed contour need not resemble a preset shape.
                // Keep its genuine points and an implicit closing edge (no haptic).
                page.strokes[index].isClosedFragment = true
                page.strokes[index].wasPrecisionClipped = true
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
                if recognized.kind != .line {
                    recognized = ShapeRecognition.snapRightAngles(recognized, thresholdDegrees: 9)
                }
                page.strokes[index].setShape(ShapeChains.snappingEndpoints(recognized,
                    to: existingAnchors, pageWidth: pageFrame.width,
                    connectedLinePairs: existingLinePairs))
            }
            if let line = page.strokes[index].shape, line.kind == .line {
                // Single unified silent snap pass for recognized straight lines on lift.
                page.strokes[index].setShape(
                    snappingRecognizedLine(line, touch: activePencil, emitHaptics: false))
            }
            if alignEnabled {
                // A newly completed line/polyline segment may join an existing
                // chain repeatedly, including closing a polygon. Curves never merge.
                for _ in 0..<min(64, page.strokes.count) {
                    if !joinConnectedLines() { break }
                }
            }
        }
        if tool == .fineliner, penSettings.options(.main).alignShapes,
           let index = page.strokes.indices.last,
           let shape = page.strokes[index].shape, shape.kind.mergesIntoPolyline {
            for _ in 0..<min(64, page.strokes.count) {
                if !joinConnectedLines() { break }
            }
        }
        if tool == .highlighter, penSettings.options(.marker).straightLine,
           let index = page.strokes.indices.last,
           page.strokes[index].shape == nil,
           let first = page.strokes[index].samples.first?.point,
           let last = page.strokes[index].samples.last?.point,
           hypot((last.x - first.x) * pageFrame.width,
                 (last.y - first.y) * pageFrame.height) > 8 {
            let line = InkShape(kind: .line, start: first, end: last)
            let snapped = snappingHighlighterLineToRightAngle(line)
            // V84: preserve "rounded" marker kind on straight lines so ends stay
            // crisp rounded rectangles perpendicular to the line direction.
            page.strokes[index].setShape(snapped)
            if legacyLiveStroke?.id == page.strokes[index].id {
                legacyLiveStroke = page.strokes[index]
            }
        }
        // A connected Draw Shape chain is committed as ONE undo step from
        // the pre-gesture snapshot; unrelated ink remains independent.
        previewShape = nil
        guard before != page.strokes else { return }
        // Keep the pre-gesture cache intact until touchesEnded can rebake the
        // eraser's dirty region. A rejected partial rebake still fully rebuilds.
        // The live stroke already contains both smoothing passes. Its geometry
        // and the undo snapshot are identical at lift: no second pass, delayed
        // morph or transient white cache redraw after releasing the Pencil.
        undoStack.append(HistoryEntry(before: before, after: page.strokes))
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
        undoTimeline.currentStepFloat = scrubTravel / 46.0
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
        // V100 (#1): Crisp elastic detent snapping between dividers matching the Squeeze Bar —
        // taut rubber-band play inside each square slot before popping elastically across
        // each divider onto the next step!
        let nearest = CGFloat(scrubCount) * 46
        let rawDelta = scrubTravel - nearest
        let elasticPlay = max(-8.5, min(8.5, rawDelta * 0.38))
        let target = CGRect(x: 4, y: 4 + nearest + elasticPlay,
                            width: 40, height: 40)
        let activeBtn = scrubRedoMode ? redoButton : undoButton
        if animateSnap {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.9,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                activeBtn.frame = target
            }
        } else {
            UIView.animate(withDuration: 0.06, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                activeBtn.frame = target
            }
        }
    }

    /// Canonical resting geometry for the top-left Undo/Redo rail and buttons.
    /// Shared by `layoutSubviews()` and `scrubUndo(_:)` so rapid back-to-back
    /// scrubs can never snapshot an animated/shrunk frame as the resting size.
    private func canonicalHistoryFrames() -> (rail: CGRect, undo: CGRect, redo: CGRect) {
        let historyWidth = 2 * barHeight
        let rail = CGRect(x: workspaceLeft + 12, y: dockCenter(.top).y - barHeight / 2,
                          width: historyWidth, height: barHeight)
        let historyButtonWidth: CGFloat = 44
        let historyButtonHeight: CGFloat = 42
        let historyGap: CGFloat = 4
        let historyStart = (historyWidth - 2 * historyButtonWidth - historyGap) / 2
        let undo = CGRect(x: historyStart, y: (barHeight - historyButtonHeight) / 2,
                          width: historyButtonWidth, height: historyButtonHeight)
        let redo = CGRect(x: historyStart + historyButtonWidth + historyGap,
                          y: (barHeight - historyButtonHeight) / 2,
                          width: historyButtonWidth, height: historyButtonHeight)
        return (rail, undo, redo)
    }

    @objc private func scrubUndo(_ gesture: HistoryScrubRecognizer) {
        switch gesture.state {
        case .began:
            restoringHistoryBar = false
            undoTimeline.alpha = 1
            historyBar.layer.removeAllAnimations()
            undoButton.layer.removeAllAnimations()
            redoButton.layer.removeAllAnimations()
            let canonical = canonicalHistoryFrames()
            scrubRedoMode = gesture.initialLocationInView.x >= canonical.rail.width / 2
            guard activePencil == nil,
                  !(scrubRedoMode ? redoStack : undoStack).isEmpty else {
                historyBar.frame = canonical.rail
                undoButton.frame = canonical.undo
                redoButton.frame = canonical.redo
                return
            }
            closePopover()
            scrubOriginal = page.strokes
            scrubIsPencil = gesture.wasPressedByPencil
            scrubCount = 0
            scrubTravel = 0
            scrubRailFrame = canonical.rail
            scrubUndoFrame = canonical.undo
            scrubRedoFrame = canonical.redo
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
            let previousPage = page.strokes
            page.strokes = count == 0 ? original :
                (scrubRedoMode ? redoStack[redoStack.count - count].after :
                    undoStack[undoStack.count - count].before)
            rebuildStrokeIndex()
            if !syncPencilKitDiff(from: previousPage, to: page.strokes) {
                let dirty = changedRegion(before: previousPage, after: page.strokes)
                if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: previousPage.count) {
                    rebuildInkLayers()
                }
            }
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
            let displayedPage = page.strokes
            page.strokes = original
            rebuildStrokeIndex()
            if displayedPage != original {
                if !syncPencilKitDiff(from: displayedPage, to: original) {
                    let dirty = changedRegion(before: displayedPage, after: original)
                    if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: displayedPage.count) {
                        rebuildInkLayers()
                    }
                }
            }
            scrubOriginal = nil
            scrubCount = 0
            scrubTravel = 0
            (scrubRedoMode ? redoButton : undoButton).isScrubbing = false
            undoButton.isHidden = false
            redoButton.isHidden = false
            restoringHistoryBar = true
            let canonical = canonicalHistoryFrames()
            let targetRail = canonical.rail
            let targetUndo = canonical.undo
            let targetRedo = canonical.redo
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
                let rest = self.canonicalHistoryFrames()
                self.historyBar.frame = rest.rail
                self.undoButton.frame = rest.undo
                self.redoButton.frame = rest.redo
            }
            if steps > 0 {
                if scrubRedoMode { performRedo(steps: steps) }
                else { performUndo(steps: steps) }
            }
            else { invalidateInk(bounds) }
        default: break
        }
    }

    private func changedRegion(before: [InkStroke], after: [InkStroke]) -> CGRect {
        let localFrame = CGRect(origin: .zero, size: pageFrame.size)
        var beforeByID: [UUID: [InkStroke]] = [:]
        var afterByID: [UUID: [InkStroke]] = [:]
        beforeByID.reserveCapacity(before.count)
        afterByID.reserveCapacity(after.count)
        for stroke in before { beforeByID[stroke.id, default: []].append(stroke) }
        for stroke in after { afterByID[stroke.id, default: []].append(stroke) }
        guard beforeByID.values.allSatisfy({ $0.count == 1 }),
              afterByID.values.allSatisfy({ $0.count == 1 }) else { return .null }
        let beforeOrder = before.map(\.id).filter { afterByID[$0] != nil }
        let afterOrder = after.map(\.id).filter { beforeByID[$0] != nil }
        // Reordering unchanged strokes can alter translucent compositing even
        // when their individual values are identical; do a full rebuild then.
        guard beforeOrder == afterOrder else { return .null }
        var identifiers = Set(beforeByID.keys)
        identifiers.formUnion(afterByID.keys)

        var region = CGRect.null
        var foundChange = false
        func include(_ stroke: InkStroke) -> Bool {
            let dirty = dirtyRect(for: stroke, frame: localFrame)
            guard !dirty.isNull, !dirty.isEmpty else { return false }
            region = region.isNull ? dirty : region.union(dirty)
            return true
        }
        for id in identifiers {
            let old = beforeByID[id] ?? []
            let new = afterByID[id] ?? []
            for index in 0..<max(old.count, new.count) {
                let previous: InkStroke? = index < old.count ? old[index] : nil
                let current: InkStroke? = index < new.count ? new[index] : nil
                if let previous, let current, previous == current { continue }
                foundChange = true
                if let previous, !include(previous) { return .null }
                if let current, !include(current) { return .null }
            }
        }
        // A no-op history entry has no dirty region; keep the safe full fallback.
        return foundChange ? region : .null
    }

    /// Computes local dirty rectangles in PencilKit reference coordinates for
    /// any structural mutation (add, remove, modify, or z-order swap via LIS)
    /// so unaffected high-resolution tiles stay sharp without full-page rebuild.
    private func referenceDirtyRects(from before: [InkStroke], to after: [InkStroke]) -> [CGRect] {
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        var beforeByID: [UUID: InkStroke] = [:]
        var afterByID: [UUID: InkStroke] = [:]
        beforeByID.reserveCapacity(before.count)
        afterByID.reserveCapacity(after.count)
        for stroke in before { beforeByID[stroke.id] = stroke }
        for stroke in after { afterByID[stroke.id] = stroke }
        guard beforeByID.count == before.count, afterByID.count == after.count else { return [] }

        var dirtyIDs: Set<UUID> = []
        for (id, old) in beforeByID {
            if let new = afterByID[id] {
                if old != new { dirtyIDs.insert(id) }
            } else {
                dirtyIDs.insert(id)
            }
        }
        for id in afterByID.keys where beforeByID[id] == nil {
            dirtyIDs.insert(id)
        }

        // Detect minimal moved strokes for Bring-to-Front / Send-to-Back using
        // Longest Increasing Subsequence over the surviving IDs' indices.
        let commonBefore = before.map(\.id).filter { afterByID[$0] != nil }
        let commonAfter = after.map(\.id).filter { beforeByID[$0] != nil }
        if commonBefore != commonAfter && !commonAfter.isEmpty {
            var beforePos: [UUID: Int] = [:]
            beforePos.reserveCapacity(commonBefore.count)
            for (idx, id) in commonBefore.enumerated() { beforePos[id] = idx }
            let seq = commonAfter.compactMap { beforePos[$0] }
            var tails: [Int] = []
            var tailIndices: [Int] = []
            var prev = Array(repeating: -1, count: seq.count)
            for (i, val) in seq.enumerated() {
                var lo = 0, hi = tails.count
                while lo < hi {
                    let mid = (lo + hi) >> 1
                    if tails[mid] < val { lo = mid + 1 } else { hi = mid }
                }
                if lo == tails.count {
                    tails.append(val)
                    tailIndices.append(i)
                } else {
                    tails[lo] = val
                    tailIndices[lo] = i
                }
                if lo > 0 { prev[i] = tailIndices[lo - 1] }
            }
            var keptInOrder: Set<Int> = []
            var cursor = tailIndices.last ?? -1
            while cursor >= 0 {
                keptInOrder.insert(cursor)
                cursor = prev[cursor]
            }
            for (i, id) in commonAfter.enumerated() where !keptInOrder.contains(i) {
                dirtyIDs.insert(id)
            }
        }

        var rects: [CGRect] = []
        rects.reserveCapacity(dirtyIDs.count * 2)
        for id in dirtyIDs {
            if let old = beforeByID[id] {
                let r = dirtyRect(for: old, frame: refFrame).insetBy(dx: -6, dy: -6).intersection(refFrame)
                if !r.isNull, !r.isEmpty { rects.append(r) }
            }
            if let new = afterByID[id] {
                let r = dirtyRect(for: new, frame: refFrame).insetBy(dx: -6, dy: -6).intersection(refFrame)
                if !r.isNull, !r.isEmpty { rects.append(r) }
            }
        }
        return rects
    }

    private func syncPencilKitDiff(from before: [InkStroke], to after: [InkStroke]) -> Bool {
        guard pencilKitProjection.superview != nil else { return false }
        let dirtyRects = referenceDirtyRects(from: before, to: after)
        guard !dirtyRects.isEmpty else { return false }
        if let live = legacyLiveStroke,
           !after.contains(where: { $0.id == live.id && $0 == live }) {
            clearLegacyLiveInk(includeHandoff: false)
        }
        if !pendingHandoffStrokes.isEmpty {
            let validIDs = Set(after.map(\.id))
            pendingHandoffStrokes.removeAll { !validIDs.contains($0.stroke.id) }
        }
        inkLayerCount = after.count
        pencilKitProjection.setCommitted(
            displayedPencilKitStrokes(),
            revision: pencilKitModelRevision,
            force: true,
            dirtyRects: dirtyRects,
            preserveUnaffectedTiles: true,
            allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
        pencilKitProjectionRevision = pencilKitModelRevision
        syncActiveLiveOverlayLayers()
        return true
    }

    /// Repairs only cached viewport tiles touched by a mutation. Uncached page
    /// areas stay absent and are rasterized from the current model only if they
    /// later enter the viewport-plus-margin rectangle.
    private func rebakeInkRegion(_ region: CGRect, previousStrokeCount: Int) -> Bool {
        if pencilKitProjection.superview != nil {
            guard !region.isNull, !region.isEmpty,
                  pageFrame.width > 0, pageFrame.height > 0 else { return false }
            let refSize = PencilKitProjectionView.referenceSize
            let refBounds = CGRect(origin: .zero, size: refSize)
            let scaleX = refSize.width / pageFrame.width
            let scaleY = refSize.height / pageFrame.height
            let refRegion = CGRect(
                x: region.minX * scaleX,
                y: region.minY * scaleY,
                width: region.width * scaleX,
                height: region.height * scaleY
            ).insetBy(dx: -8, dy: -8).intersection(refBounds)
            guard !refRegion.isNull, !refRegion.isEmpty else { return false }
            inkLayerCount = page.strokes.count
            pencilKitProjection.setCommitted(
                displayedPencilKitStrokes(),
                revision: pencilKitModelRevision,
                force: true,
                dirtyRects: [refRegion],
                preserveUnaffectedTiles: true,
                allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
            pencilKitProjectionRevision = pencilKitModelRevision
            syncActiveLiveOverlayLayers()
            return true
        }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var repaired = false
        var diagnosticCandidateCount = 0
        var diagnosticTileCount = 0
        var diagnosticRenderedStrokeCount = 0
        defer {
            if diagnosticStart > 0 {
                let elapsed = (CACurrentMediaTime() - diagnosticStart) * 1000
                performanceDiagnostics.record(.regionalRepair, milliseconds: elapsed)
                performanceDiagnostics.recordRegionalRepair(width: region.width,
                    height: region.height, candidates: diagnosticCandidateCount,
                    tiles: diagnosticTileCount, renderedStrokes: diagnosticRenderedStrokeCount,
                    succeeded: repaired, milliseconds: elapsed)
                performanceDiagnostics.increment(repaired ? .regionalRepairSuccesses : .regionalRepairFailures)
            }
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0,
              inkLayerCount == previousStrokeCount,
              inkTiles.values.allSatisfy({ $0.strokeCount == previousStrokeCount }),
              !region.isNull, !region.isEmpty else { return false }

        let referenceScale = CGSize(width: spatialReferenceWidth / frame.width,
                                    height: inkReferenceFrame.height / frame.height)
        let pageRegion = CGRect(x: region.minX * referenceScale.width,
                                y: region.minY * referenceScale.height,
                                width: region.width * referenceScale.width,
                                height: region.height * referenceScale.height)
            .insetBy(dx: -inkTileCandidateMargin, dy: -inkTileCandidateMargin)
        let clippedPageRegion = pageRegion.intersection(inkReferenceFrame)
        guard !clippedPageRegion.isNull, !clippedPageRegion.isEmpty else {
            inkLayerCount = page.strokes.count
            for key in Array(inkTiles.keys) {
                guard var tile = inkTiles[key] else { continue }
                tile.strokeCount = page.strokes.count
                storeInkTile(tile, for: key)
            }
            repaired = true
            return true
        }

        let queryRegion = clippedPageRegion.insetBy(dx: -inkTileCandidateMargin,
                                                    dy: -inkTileCandidateMargin)
        let localCandidates = cachedInkStrokes(
            intersecting: normalizedInkRect(queryRegion),
            prefixCount: page.strokes.count)
        diagnosticCandidateCount = localCandidates.count
        let referenceFrame = inkReferenceFrame
        for key in Array(inkTiles.keys) where inkTileRect(for: key).intersects(clippedPageRegion) {
            diagnosticTileCount += 1
            guard var tile = inkTiles[key], tile.strokeCount == previousStrokeCount else {
                return false
            }
            let tileContent = inkTileContentRect(for: key)
            let clippedRegion = clippedPageRegion.intersection(tileContent)
            guard !clippedRegion.isNull, !clippedRegion.isEmpty else { continue }
            for layerIndex in 0...3 {
                let intersecting = orderedLayerStrokes(
                    localCandidates.filter { inkLayer(for: $0) == layerIndex },
                    layer: layerIndex).filter {
                        dirtyRect(for: $0, frame: referenceFrame).intersects(clippedRegion)
                    }
                diagnosticRenderedStrokeCount += intersecting.count
                let layer: CGLayer
                if let existing = tile.layers[layerIndex] {
                    layer = existing
                } else if !intersecting.isEmpty,
                          let created = makeInkLayer(size: tileContent.size, scale: tile.scale) {
                    layer = created
                } else if !intersecting.isEmpty {
                    return false
                } else {
                    continue
                }
                guard let bitmap = layer.context else { return false }
                bitmap.saveGState()
                bitmap.translateBy(x: -tileContent.minX, y: -tileContent.minY)
                bitmap.clip(to: clippedRegion)
                bitmap.clear(clippedRegion)
                prepareInkContext(bitmap)
                for stroke in intersecting {
                    renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false,
                              cachedBase: true, stage: .regionalRepair)
                }
                bitmap.restoreGState()
                tile.layers[layerIndex] = layer
            }
            tile.strokeCount = page.strokes.count
            tile.estimatedBytes = inkTileEstimatedBytes(tileContent, scale: tile.scale,
                                                        layers: tile.layers)
            storeInkTile(tile, for: key)
        }

        inkLayerCount = page.strokes.count
        // Tiles outside the changed region are still correct; only their model
        // prefix changed, not their already-composited pixels.
        for key in Array(inkTiles.keys) {
            guard var tile = inkTiles[key], tile.strokeCount != page.strokes.count else { continue }
            tile.strokeCount = page.strokes.count
            storeInkTile(tile, for: key)
        }
        invalidateInk(region.offsetBy(dx: frame.minX, dy: frame.minY))
        repaired = true
        return true
    }

    private func performUndo(steps: Int) {
        guard activePencil == nil, steps > 0, !undoStack.isEmpty else { return }
        dismissBar3Windows()
        clearSelection()
        let before = page.strokes
        for _ in 0..<min(steps, undoStack.count) {
            let entry = undoStack.removeLast()
            page.strokes = entry.before
            redoStack.append(entry)
            if redoStack.count > 30 { redoStack.removeFirst() }
        }
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: before, to: page.strokes) {
            let dirty = changedRegion(before: before, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                invalidateInkLayers()
                rebuildInkLayers()
            }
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
        dismissBar3Windows()
        clearSelection()
        let before = page.strokes
        for _ in 0..<min(steps, redoStack.count) {
            let entry = redoStack.removeLast()
            page.strokes = entry.after
            undoStack.append(entry)
            if undoStack.count > 30 { undoStack.removeFirst() }
        }
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: before, to: page.strokes) {
            let dirty = changedRegion(before: before, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                invalidateInkLayers()
                rebuildInkLayers()
            }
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
        // V99 (#7): Block Pencil double-tap while any large modal window is open.
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard UIPencilInteraction.preferredTapAction != .ignore else { return }
        let currentlySelected = queuedTool?.tool ?? tool
        select(currentlySelected == .eraser ? lastNonEraserTool : .eraser,
               pencilGesture: true)
    }

    // MARK: - Lasso, whole-stroke selection and editing

    // Every index-based lookup below trusts `strokeIndicesByID` only when the
    // recorded slot still holds the requested ID. A page mutation that has not
    // rebuilt the index yet therefore degrades to the old linear scan instead
    // of returning a wrong or missing stroke.
    private func strokeIndices(of id: UUID) -> [Int] {
        if let cached = strokeIndicesByID[id], !cached.isEmpty,
           cached.allSatisfy({ page.strokes.indices.contains($0) && page.strokes[$0].id == id }) {
            return cached
        }
        var scanned: [Int] = []
        for index in page.strokes.indices where page.strokes[index].id == id {
            scanned.append(index)
        }
        return scanned
    }

    /// Page-ordered hit candidates around a contact point. Geometry still runs
    /// through the exact existing hit test; the spatial grid only removes ink
    /// whose padded bounds cannot intersect this local contact area.
    private func nearbyStrokeIndices(at normalizedPoint: CGPoint,
                                     radiusInPoints: CGFloat) -> [Int] {
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else { return [] }
        let center = CGPoint(x: frame.minX + normalizedPoint.x * frame.width,
                             y: frame.minY + normalizedPoint.y * frame.height)
        let radius = max(0, radiusInPoints)
        let query = CGRect(x: center.x - radius, y: center.y - radius,
                           width: 2 * radius, height: 2 * radius)
        // Notes and strokes share the same padded page-space grid, so even a
        // note sheet with no Pencil samples is a local lookup, not a page scan.
        let candidateIDs = strokeIDs(near: query)
        var indices: [Int] = []
        for id in candidateIDs { indices.append(contentsOf: strokeIndicesByID[id] ?? []) }
        return Array(Set(indices)).sorted()
    }

    private func nearbyStrokes(at normalizedPoint: CGPoint,
                               radiusInPoints: CGFloat) -> [InkStroke] {
        nearbyStrokeIndices(at: normalizedPoint, radiusInPoints: radiusInPoints)
            .compactMap { page.strokes.indices.contains($0) ? page.strokes[$0] : nil }
    }

    private func strokes(intersecting normalizedRect: CGRect) -> [InkStroke] {
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0,
              !normalizedRect.isNull, !normalizedRect.isEmpty else { return [] }
        let query = CGRect(x: frame.minX + normalizedRect.minX * frame.width,
                           y: frame.minY + normalizedRect.minY * frame.height,
                           width: normalizedRect.width * frame.width,
                           height: normalizedRect.height * frame.height)
        let candidateIDs = strokeIDs(near: query)
        var indices: [Int] = []
        for id in candidateIDs { indices.append(contentsOf: strokeIndicesByID[id] ?? []) }
        return Array(Set(indices)).sorted()
            .compactMap { page.strokes.indices.contains($0) ? page.strokes[$0] : nil }
    }

    private func indexOfStroke(withID id: UUID) -> Int? {
        if let index = strokeIndex[id], page.strokes.indices.contains(index),
           page.strokes[index].id == id {
            return index
        }
        return strokeIndices(of: id).first
    }

    /// First note sheet carrying `id`, matching the former
    /// `firstIndex(where: { $0.id == id && $0.isNote })` order exactly.
    private func indexedNoteIndex(withID id: UUID) -> Int? {
        for index in strokeIndices(of: id) where page.strokes[index].isNote {
            return index
        }
        return nil
    }

    private func indexedStroke(withID id: UUID) -> InkStroke? {
        guard let index = indexOfStroke(withID: id) else { return nil }
        return page.strokes[index]
    }

    /// First note sheet carrying `id`, matching the former
    /// `first(where: { $0.id == id && $0.isNote })` order exactly.
    private func indexedNote(withID id: UUID) -> InkStroke? {
        guard let index = indexedNoteIndex(withID: id) else { return nil }
        return page.strokes[index]
    }

    /// Selected strokes in page order. Reading the order index avoids walking
    /// the whole page for every overlay and hit-test pass; the sort keeps the
    /// pre-existing ordering contract of the former `filter`.
    private var selectedStrokes: [InkStroke] {
        guard !selectedIDs.isEmpty else { return [] }
        var indices: [Int] = []
        indices.reserveCapacity(selectedIDs.count)
        for id in selectedIDs { indices.append(contentsOf: strokeIndices(of: id)) }
        guard !indices.isEmpty else { return [] }
        if indices.count > 1 { indices.sort() }
        return indices.map { page.strokes[$0] }
    }

    private func updateSelectionOverlay() {
        updateFingerScrollViewTouchPolicy()
        selectionOverlay.paper = pageFrame
        let clipTop = canvasRect.minY
        // V85 (#4): Never clip Lasso contours, Resize handles, rotation knob,
        // or Edit Points handles to pageFrame — allow rendering beyond paper edges.
        selectionOverlay.clipRect = CGRect(x: 0, y: clipTop,
            width: bounds.width, height: max(0, bounds.height - clipTop))
        selectionOverlay.transferHighlight = (dropTargetNoteID ?? dragSourceNoteID).flatMap { id in
            indexedNote(withID: id).map(StickyNoteGeometry.rect)
        }
        selectionOverlay.inkColor = lassoColor
        selectionOverlay.closeWhileDrawing = lassoMode == .rectangle || closeLassoWhileDrawing
        selectionOverlay.directShape = selectionDirectShape != nil
        selectionOverlay.lasso = lassoPoints
        selectionOverlay.selectedPath = selectionPath
        if let id = selectionDirectShape, let stroke = indexedStroke(withID: id) {
            selectionOverlay.shapeHandles = stroke.shape?.editHandles() ??
                (stroke.wasPrecisionClipped ? clippedHandleIndices.compactMap {
                    stroke.samples.indices.contains($0) ? stroke.samples[$0].point : nil
                } : [])
            // V84: Never show dashed frame lines around circles/ovals in Edit Points.
            selectionOverlay.shapeFrameCorners = []
            // V97 (#15): Populate dynamic curve "+" handles & elbow pill grip visuals.
            if let shape = stroke.shape, shape.kind == .dynamicCurve {
                selectionOverlay.dynamicCurveMode = true
                selectionOverlay.dynamicElbowMode = false
                let plusList = DynamicCurveGeometry.curvePlusHandles(
                    controlPoints: shape.vertices, paperRect: pageFrame)
                selectionOverlay.dynamicPlusHandles = plusList.map(\.point)
                selectionOverlay.dynamicElbowPillAngles = [:]
            } else if let shape = stroke.shape, shape.kind == .dynamicElbow {
                selectionOverlay.dynamicCurveMode = false
                selectionOverlay.dynamicElbowMode = true
                selectionOverlay.dynamicPlusHandles = []
                let grips = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices)
                var pillAngles: [Int: CGFloat] = [:]
                for (idx, grip) in grips.enumerated() where grip.segmentIndex != nil {
                    pillAngles[idx] = grip.isHorizontal ? 0 : (.pi * 0.5)
                }
                selectionOverlay.dynamicElbowPillAngles = pillAngles
            } else {
                selectionOverlay.dynamicCurveMode = false
                selectionOverlay.dynamicElbowMode = false
                selectionOverlay.dynamicPlusHandles = []
                selectionOverlay.dynamicElbowPillAngles = [:]
            }
        } else {
            selectionOverlay.shapeHandles = []
            selectionOverlay.shapeFrameCorners = []
            selectionOverlay.dynamicCurveMode = false
            selectionOverlay.dynamicElbowMode = false
            selectionOverlay.dynamicPlusHandles = []
            selectionOverlay.dynamicElbowPillAngles = [:]
            selectionOverlay.tappedDynamicPointIndex = nil
        }
        selectionOverlay.resizeMode = selectionResize
        selectionOverlay.textEditMode = textSelectionMode == .textEdit
        selectionOverlay.textBoxEditMode = textSelectionMode == .textBoxEdit
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData, selectionResize {
            selectionOverlay.tableMode = true
            selectionOverlay.activeTableData = td
            selectionOverlay.tableDividerDots = TableGeometry.dividerDots(for: td)
            selectionOverlay.allowsRotation = false
        } else {
            selectionOverlay.tableMode = false
            selectionOverlay.activeTableData = nil
            selectionOverlay.tableDividerDots = []
            selectionOverlay.hoveredTableBoxHandleIndex = nil
            selectionOverlay.activeTableBoxHandleIndex = nil
            selectionOverlay.hoveredTableDotIndex = nil
            selectionOverlay.activeTableDotIndex = nil
            selectionOverlay.hoveredTableAddColumn = false
            selectionOverlay.hoveredTableAddRow = false
            selectionOverlay.tableDeleteHighlightRect = nil
            selectionOverlay.tableDeleteBadgeScreenPoint = nil
            selectionOverlay.allowsRotation = textSelectionMode != .textEdit &&
                selectedTableStroke == nil &&
                !selectedStrokes.contains(where: { $0.isNote })
        }
        let visible = !selectionHiddenForNavigation && (lassoPoints.count >= 2 || !selectedIDs.isEmpty)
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
        if !visible { closeArrowheadBar(animated: false) }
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
        guard !selectionHiddenForNavigation, transformTouch == nil,
              !selectedIDs.isEmpty,
              let selected = SelectionGeometry.bounds(of: selectedStrokes) else {
            setSelectionBarVisible(false)
            return
        }
        // Direct point mode must still expose the switch to bounding-box resize.
        let noResize = selectionResize
        selectionBar.resizing = noResize
        let textOnlySelection = (textSelectionMode == .textBoxEdit || textSelectionMode == .textEdit) &&
            !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isText)
        selectionBar.allowsTextActions = textOnlySelection
        if textOnlySelection, let fmt = selectedStrokes.first?.textData?.formatting {
            let displayedFmt = (editingTextStrokeID != nil) ? activeTextFormatting : fmt
            selectionBar.updateTextActionVisuals(formatting: displayedFmt, activeAction: activeSelectionTextAction)
        }
        selectionBar.allowsRecolor = selectedStrokes.contains { !$0.isImage }
        selectionBar.allowsStrokeSettings = selectedStrokes.contains { eligibleForStrokeSettings($0) }
        selectionBar.allowsArrowheadActions = !selectedStrokes.isEmpty &&
            selectedStrokes.allSatisfy(\.supportsArrowheads)
        let isSingleTableSelection = selectedTableStroke != nil
        selectionBar.allowsResize = !(isSingleTableSelection && selectionResize) &&
            !selectedStrokes.allSatisfy { $0.isNote && $0.noteCollapsed }
        // V100 (#12): Duplicate is disabled for tables (tables cannot overlap other tables).
        selectionBar.allowsDuplicate = !isSingleTableSelection && !selectedStrokes.contains(where: \.isTable)
        let selectedImages = selectedStrokes.filter(\.isImage)
        // V100 (#4): Enable "Bild zuschneiden" whenever at least 1 and at most 1 image is
        // selected, regardless of what other objects are also selected!
        selectionBar.allowsCropImage = selectedImages.count == 1
        let notes = selectedStrokes.filter(\.isNote)
        // V84: "Einklappen" is available whenever min 1 & max 1 unfolded note is selected
        // (and "Aufklappen" when a single folded note is selected in Normal mode).
        selectionBar.noteAction = notes.count == 1 ?
            (notes[0].noteCollapsed && !selectionResize ? .unfold :
                !notes[0].noteCollapsed ? .fold : nil) : nil
        // V84: "Punkte verschieben" is available whenever min 1 & max 1 editable geometric object is selected.
        let editableGeometryCount = selectedStrokes.filter { editablePointShape($0) }.count
        selectionBar.allowsPointsMode = selectionDirectShape == nil && editableGeometryCount == 1
        // Unified screen-edge placement across all modes: compare free vertical
        // space above vs below the selection (also respecting the software keyboard
        // in `.textEdit`) and clamp width so horizontal scrolling takes over cleanly.
        let safeTop = canvasRect.minY + 8
        let safeBottom = bounds.height - max(safeAreaInsets.bottom, activeKeyboardHeight) - 8
        let safeLeft = workspaceLeft + 8
        let safeRight = bounds.maxX - 8
        let safeWidth = max(120, safeRight - safeLeft)
        guard safeBottom - safeTop >= 44 else {
            setSelectionBarVisible(false)
            return
        }
        let barHeight: CGFloat = 40
        let barWidth = min(selectionBar.preferredWidth, safeWidth)
        // Anchor to the actual selected contour / shape bounds.
        // V98 (#4): In Edit Points mode, union the visual contour with ALL actual editable
        // handle points (e.g., heavily rounded triangle apex vertices sit well above the rounded
        // curve!) so the Lasso Bar never overlaps the top edit point.
        let pathBox: CGRect
        if let shapeID = selectionDirectShape {
            var expanded = selected
            var handlePts: [CGPoint] = []
            if let directStroke = indexedStroke(withID: shapeID) {
                if let shape = directStroke.shape {
                    if shape.kind == .dynamicElbow {
                        handlePts = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices).map(\.point)
                    } else if shape.kind == .dynamicCurve {
                        handlePts = shape.vertices
                    } else if !shape.vertices.isEmpty {
                        handlePts = shape.vertices
                    } else if !shape.corners.isEmpty {
                        handlePts = shape.corners
                    } else {
                        handlePts = [shape.start, shape.end]
                    }
                } else {
                    handlePts = selectionOverlay.shapeHandles
                }
            }
            for pt in handlePts {
                let minX = min(expanded.minX, pt.x)
                let minY = min(expanded.minY, pt.y)
                let maxX = max(expanded.maxX, pt.x)
                let maxY = max(expanded.maxY, pt.y)
                expanded = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            pathBox = expanded
        } else if let first = selectionPath.first {
            let xs = selectionPath.map(\.x), ys = selectionPath.map(\.y)
            let minX = xs.min() ?? first.x, maxX = xs.max() ?? first.x
            let minY = ys.min() ?? first.y, maxY = ys.max() ?? first.y
            pathBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        } else { pathBox = selected }
        var box = selectionOverlay.screen(pathBox)
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData, selectionResize {
            box = TableGeometry.resizeBoxGeometry(for: td, pageFrame: pageFrame).boxRect
        }
        let handleClearance: CGFloat = selectionDirectShape != nil ? 12 : (selectionResize ? 10 : 0)
        let rawTop = box.minY - handleClearance
        let boxTop = selectionOverlay.rotationHandle().map { min(rawTop, $0.y - 16) } ?? rawTop
        let boxBottom = box.maxY + handleClearance
        let gap: CGFloat = 14
        let spaceAbove = boxTop - safeTop
        let spaceBelow = safeBottom - boxBottom
        let needed = barHeight + gap
        let y: CGFloat
        if spaceAbove >= needed && spaceBelow >= needed {
            // Both sides fit comfortably: keep below in Resize (away from top
            // rotation grip), above in Normal/Edit Points, or pick side with
            // clearly more room near the top edge.
            y = selectionResize ? (boxBottom + gap) : (boxTop - gap - barHeight)
        } else if spaceAbove >= needed {
            y = boxTop - gap - barHeight
        } else if spaceBelow >= needed {
            y = boxBottom + gap
        } else {
            // Selection spans nearly the whole viewport height: anchor cleanly
            // to whichever edge has more screen room, never hiding the bar.
            y = spaceAbove >= spaceBelow ? safeTop : (safeBottom - barHeight)
        }
        let clampedY = max(safeTop, min(safeBottom - barHeight, y))
        // V100 (#9): Horizontally center the Lasso Bar on the VISIBLE on-screen portion
        // of the selection (not the off-screen total selection center).
        let visibleViewport = CGRect(x: safeLeft, y: safeTop,
                                     width: max(1, safeRight - safeLeft),
                                     height: max(1, safeBottom - safeTop))
        let visibleSelection = box.intersection(visibleViewport)
        let anchorMidX = (!visibleSelection.isNull && visibleSelection.width > 1)
            ? visibleSelection.midX
            : box.midX
        let clampedX = max(safeLeft, min(safeRight - barWidth, anchorMidX - barWidth / 2))
        selectionBar.frame = CGRect(x: clampedX, y: clampedY, width: barWidth, height: barHeight)
        selectionBar.setColors(selectedColorsForSelectionBar())
        setSelectionBarVisible(true)
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
        if arrowheadBarPopover != nil { positionArrowheadBar() }
    }

    /// V92: Resolves exact colors for the Selection Bar color circle:
    /// - In `.textEdit`: selected character range colors (`TextBoxData.colorHexes(in:)`)
    ///   or current caret typing color when selection is empty.
    /// - In `.textBoxEdit` / general selection: all distinct colors inside selected Text Boxes
    ///   plus appearance colors of selected non-image ink/shapes (enabling split/rainbow circles).
    private func selectedColorsForSelectionBar() -> [String] {
        if let editID = editingTextStrokeID,
           let data = indexedStroke(withID: editID)?.textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                let colors = data.colorHexes(in: sel)
                if !colors.isEmpty { return colors }
            }
            return [activeTypingFormatting.colorHex]
        }
        var colors: [String] = []
        for stroke in selectedStrokes {
            if stroke.isText, let data = stroke.textData {
                let len = (data.text as NSString).length
                if len > 0 {
                    colors.append(contentsOf: data.colorHexes(in: NSRange(location: 0, length: len)))
                } else {
                    colors.append(data.formatting.colorHex)
                }
            } else if !stroke.isImage {
                colors.append(stroke.appearance.color)
            }
        }
        return colors
    }

    private func returnToTextToolPreservingPin() {
        returnToTextToolWhenCleared = false
        guard isTextToolPinned,
              let textBtn = preparedButtons.first(where: { $0.0 == .text })?.1 else { return }
        selectPrepared(.text, from: textBtn, userInitiated: false)
        refreshTextDock()
    }

    private func reconcileSelectionAfterHistory() {
        selectedIDs.formIntersection(Set(page.strokes.map(\.id)))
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
        selectionHiddenForNavigation = false
        if !lassoLiveEditedStrokeIDs.isEmpty {
            lassoLiveEditedStrokeIDs.removeAll()
            syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: true)
            syncActiveLiveOverlayLayers()
            pencilKitProjection.invalidateLiveInk()
        }
        selectionPath.removeAll()
        lassoPoints.removeAll()
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        textSelectionMode = .none
        tableDragSession = nil
        tablePendingDeleteAxis = nil
        tablePendingDeleteIndex = nil
        activeTableTouch = nil
        pasteMenuInteraction.dismissMenu()
        selectionMenuRequested = false
        pasteMenuVisible = false
        closeArrowheadBar(animated: false)
        selectionOverlay.hoveredHandleIndex = nil
        selectionOverlay.hoveredPlusIndex = nil
        selectionOverlay.hoveredRotationHandle = false
        selectionOverlay.tappedDynamicPointIndex = nil
        if penSelectionOnly && penPanel != nil { closePenPanel(animated: true) }
        updateSelectionOverlay()
    }

    private func isDirectEditableShape(_ stroke: InkStroke?) -> Bool {
        guard let stroke, !stroke.isNote, !stroke.isImage, !stroke.isText, stroke.tool != .tape else { return false }
        return stroke.shape != nil || stroke.wasPrecisionClipped || stroke.isClosedFragment
    }

    private func selectSingleStroke(_ id: UUID) {
        // V93: Single-tapped Text Boxes (including inside Sticky Notes) ALWAYS enter
        // dedicated `.textBoxEdit` mode and NEVER fall into normal Lasso selection!
        if indexedStroke(withID: id)?.isText == true {
            enterTextBoxEdit(for: id)
            return
        }
        selectedIDs = [id]
        selectionResize = false
        textSelectionMode = .none
        let stroke = indexedStroke(withID: id)
        selectionDirectShape = isDirectEditableShape(stroke) ? id : nil
        if stroke?.isText != true && (isTextToolPinned || returnToTextToolWhenCleared) {
            isTextToolPinned = false
            returnToTextToolWhenCleared = false
            refreshTextDock()
        }
        if let stroke, stroke.wasPrecisionClipped && stroke.shape == nil {
            clippedHandleIndices = SelectionGeometry.editableIndices(of: stroke)
        } else { clippedHandleIndices = [] }
        if let stroke, stroke.isNote {
            let box = StickyNoteGeometry.rect(stroke)
            selectionPath = [CGPoint(x: box.minX, y: box.minY),
                             CGPoint(x: box.maxX, y: box.minY),
                             CGPoint(x: box.maxX, y: box.maxY),
                             CGPoint(x: box.minX, y: box.maxY)]
        } else if let stroke, stroke.isImage {
            selectionPath = ImageGeometry.corners(of: stroke)
        } else if let stroke, stroke.isText {
            selectionPath = TextBoxGeometry.corners(of: stroke)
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
        for index in noteIndices.reversed() where page.strokes.indices.contains(index) {
            let candidate = page.strokes[index]
            if StickyNoteGeometry.contains(point, note: candidate) { return candidate }
        }
        return nil
    }

    private func toggleNote(_ id: UUID) {
        guard let index = indexedNoteIndex(withID: id) else { return }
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

    private func handleTapeTap(at point: CGPoint, pencil: Bool = false) -> Bool {
        // V84: Tapping Tape (Pencil in Lasso or finger in ANY tool) toggles reveal
        // (no shadow + semi-transparent; second tap restores opaque + shadow).
        if pencil && (tool != .lasso || !extraLassoFilters[2]) { return false }
        guard let index = tapeIndex(at: point), page.strokes.indices.contains(index) else {
            return false
        }
        let before = page.strokes
        let previousSuppress = suppressPencilKitModelSync
        if pencilKitProjection.superview != nil { suppressPencilKitModelSync = true }
        page.strokes[index].tapeRevealed.toggle()
        suppressPencilKitModelSync = previousSuppress
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: before, to: page.strokes) {
            let dirty = changedRegion(before: before, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                rebuildInkLayers()
            }
        }
        return true
    }

    /// Places a square Sticky Note sized relative to the current screen/zoom in
    /// fixed page coordinates, in the selected note color, unfolded, and switches
    /// immediately to Lasso Resize mode with the new note selected.
    private func placeStickyNote(at location: CGPoint) {
        guard containsPage(location), pageFrame.width > 0, pageFrame.height > 0 else { return }
        let before = page.strokes
        let color = NoteColorDock.colors[noteDock.selectedIndex]
        let screenSide: CGFloat = min(190, max(120, min(canvasRect.width, canvasRect.height) * 0.24))
        let note = StickyNoteGeometry.make(
            at: normalized(location),
            color: color,
            size: CGSize(width: screenSide / pageFrame.width,
                         height: screenSide / pageFrame.height))
        page.strokes.append(note)
        commitSelectionMutation(before)
        select(.lasso)
        selectSingleStroke(note.id)
        performSelectionAction(.resize, feedback: false)
    }

    /// V85 (#14): Geometric shapes owned by an unfolded Sticky Note that extend
    /// outside its border must stay tappable outside the note too.
    private func isVisibleForOutsideTap(_ stroke: InkStroke) -> Bool {
        guard let parentID = stroke.noteParent else { return true }
        guard let parent = indexedNote(withID: parentID) else { return false }
        return !parent.noteCollapsed
    }

    private func hitImageStroke(at point: CGPoint, among candidates: [InkStroke]) -> UUID? {
        for stroke in candidates.reversed() where stroke.isImage && !stroke.isLocked {
            if SelectionGeometry.contains(point, polygon: ImageGeometry.corners(of: stroke)) {
                return stroke.id
            }
        }
        return nil
    }

    /// Picks the highest-priority target when tapping at a normalized point on
    /// an unfolded note: front objects layered above the note, then tappable
    /// text boxes, editable content, or images inside the note, otherwise the note itself.
    private func resolveNoteTapTarget(at point: CGPoint, note: InkStroke,
                                      hitRadiusPoints: CGFloat) -> UUID {
        let radius = hitRadiusPoints / max(1, pageFrame.width)
        if let noteIdx = indexedNoteIndex(withID: note.id) {
            let frontCandidates = page.strokes[(noteIdx + 1)...].filter { stroke in
                !stroke.isNote && stroke.noteParent == nil && stroke.tool != .tape
            }
            if lassoIncludeText, let frontText = hitTextStroke(at: point, among: Array(frontCandidates)) {
                return frontText
            }
            if let frontHit = SelectionGeometry.hitEditableShape(point, strokes: frontCandidates,
                                                                 radius: radius) {
                return frontHit
            }
            if let frontImg = hitImageStroke(at: point, among: Array(frontCandidates)) {
                return frontImg
            }
        }
        let insideAll = nearbyStrokes(at: point, radiusInPoints: hitRadiusPoints).filter {
            $0.noteParent == note.id
        }
        // V93: Search ALL Text Boxes parented to this Sticky Note directly (not just spatial
        // grid subset) so tapping a text box inside a Sticky Note ALWAYS hits it cleanly!
        let noteTextBoxes = page.strokes.filter { $0.noteParent == note.id && $0.isText }
        if lassoIncludeText, let insideText = hitTextStroke(at: point, among: noteTextBoxes) {
            return insideText
        }
        let insideCandidates = insideAll.filter { editablePointShape($0) }
        if let insideHit = SelectionGeometry.hitEditableShape(point, strokes: insideCandidates,
                                                              radius: radius) {
            return insideHit
        }
        if lassoIncludeImages, let insideImg = hitImageStroke(at: point, among: insideAll) {
            return insideImg
        }
        return note.id
    }

    private func finishLasso(at point: CGPoint) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        let diagnosticMode = lassoMode
        var diagnosticPolygonPointCount = lassoPoints.count
        var diagnosticCandidateCount = 0
        var diagnosticCandidateSamples = 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.recordLassoFinish(mode: diagnosticMode,
                    polygonPoints: diagnosticPolygonPointCount,
                    candidateStrokes: diagnosticCandidateCount,
                    candidateSamples: diagnosticCandidateSamples,
                    selectedStrokes: selectedIDs.count,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let end = normalized(point)
        let first = lassoPoints.first ?? end
        var maxDistFromFirst = hypot((end.x - first.x) * pageFrame.width,
                                     (end.y - first.y) * pageFrame.height)
        for samplePoint in lassoPoints {
            let d = hypot((samplePoint.x - first.x) * pageFrame.width,
                          (samplePoint.y - first.y) * pageFrame.height)
            if d > maxDistFromFirst { maxDistFromFirst = d }
        }
        let isTapGesture: Bool
        if lassoMode == .rectangle {
            isTapGesture = hypot((end.x - first.x) * pageFrame.width,
                                 (end.y - first.y) * pageFrame.height) < 10
        } else {
            // Only treat a freehand lasso as a tap if the pointer never moved
            // away from `first` — a quick closed loop returning near `first`
            // must NEVER be misclassified as a tap!
            isTapGesture = maxDistFromFirst < 10
        }
        if isTapGesture {
            // V98 (#3): Always clear any live tap/micro-jitter `lassoPoints` immediately so an
            // accidental click in Lasso mode NEVER leaves a tiny ghost mini-selection on screen.
            lassoPoints.removeAll()
            updateSelectionOverlay()
            if !selectedIDs.isEmpty {
                // V89: Second tap on an already-selected Text Box in Textfeld bearbeiten
                // immediately switches to Text bearbeiten with cursor at the tap point!
                if textSelectionMode == .textBoxEdit, selectedIDs.count == 1,
                   let id = selectedIDs.first, selectionContains(end) {
                    beginEditingTextStroke(withID: id, newlyCreated: false, tapScreenPoint: point)
                    return
                }
                // Strict 3-mode rule: when something is already selected,
                // tapping inside keeps the selection and tapping outside clears it.
                // V92 Red Pin: clearing a `.textBoxEdit` selection that originated from
                // the pinned Text tool returns immediately to `.text` (keeping Pin active).
                if !selectionContains(end) {
                    let returnToText = textSelectionMode == .textBoxEdit &&
                        returnToTextToolWhenCleared && isTextToolPinned
                    clearSelection()
                    if returnToText { returnToTextToolPreservingPin() }
                }
                return
            }
            // V92 Unified Layer Order: check topmost paper object (Text Box / Note / Image / Shape)
            // in reverse `page.strokes` array order so frontmost item wins every tap!
            let topNote = note(at: end)
            let topText = lassoIncludeText ? hitTextStroke(at: end, among: page.strokes.filter { $0.noteParent == nil }) : nil
            let topNoteIdx = topNote.flatMap { indexedNoteIndex(withID: $0.id) } ?? -1
            let topTextIdx = topText.flatMap { indexOfStroke(withID: $0) } ?? -1
            if let textHit = topText, topTextIdx > topNoteIdx {
                enterTextBoxEdit(for: textHit)
                return
            }
            if let sourceNote = topNote {
                if sourceNote.noteCollapsed {
                    toggleNote(sourceNote.id)
                    return
                }
                if handleTapeTap(at: end, pencil: true) { return }
                let targetID = resolveNoteTapTarget(at: end, note: sourceNote, hitRadiusPoints: 10)
                if targetID == sourceNote.id && !lassoIncludeNotes { return }
                if indexedStroke(withID: targetID)?.isText == true {
                    enterTextBoxEdit(for: targetID)
                    return
                }
                selectSingleStroke(targetID)
                // V85 (#11 & #22): Tapping an unfolded Sticky Note or Image enters Resize mode directly!
                if targetID == sourceNote.id || indexedStroke(withID: targetID)?.isImage == true {
                    performSelectionAction(.resize, feedback: false)
                }
                return
            }
            if let textHit = topText {
                enterTextBoxEdit(for: textHit)
                return
            }
            if handleTapeTap(at: end, pencil: true) { return }
            let outsideCandidates = nearbyStrokes(at: end, radiusInPoints: 10)
                .filter { isVisibleForOutsideTap($0) }
            // V93: Protruding Text Boxes attached to unfolded Sticky Notes enter `.textBoxEdit`!
            if lassoIncludeText,
               let protrudingText = hitTextStroke(at: end, among: outsideCandidates) {
                enterTextBoxEdit(for: protrudingText)
                return
            }
            if let hit = SelectionGeometry.hitEditableShape(end,
                strokes: outsideCandidates,
                radius: 10 / max(1, pageFrame.width)) {
                selectSingleStroke(hit)
                return
            }
            if lassoIncludeImages, let imgHit = hitImageStroke(at: end, among: outsideCandidates) {
                selectSingleStroke(imgHit)
                performSelectionAction(.resize, feedback: false)
                return
            }
            // V100 (#12): Tapping a table line in Lasso enters Table Resize mode directly.
            if let tableID = hitTableLine(at: point) {
                selectTable(tableID)
                return
            }
            return
        }
        if lassoMode == .rectangle {
            lassoPoints = [first, CGPoint(x: end.x, y: first.y), end,
                           CGPoint(x: first.x, y: end.y)]
        } else if let last = lassoPoints.last,
                  hypot((end.x - last.x) * pageFrame.width,
                        (end.y - last.y) * pageFrame.height) > 0.5 {
            lassoPoints.append(end)
        }
        let polygon = lassoPoints
        diagnosticPolygonPointCount = polygon.count
        let xs = polygon.map(\.x), ys = polygon.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let selectionRect = CGRect(x: minX, y: minY,
                                   width: maxX - minX, height: maxY - minY)
        // V98 (#3): Reject tiny/degenerate micro-drags across ALL polygon counts (2, 3, or 4+)
        // so accidental clicks or tiny jitters never create empty/tiny mini-selections.
        let widthPts = selectionRect.width * pageFrame.width
        let heightPts = selectionRect.height * pageFrame.height
        if polygon.count < 3 || widthPts < 8 || heightPts < 8 || (widthPts * heightPts) < 96 {
            let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
            lassoPoints = [center]
            finishLasso(at: CGPoint(x: pageFrame.minX + center.x * pageFrame.width,
                                    y: pageFrame.minY + center.y * pageFrame.height))
            return
        }
        // Guard against any stale or unbuilt spatial index before querying.
        if !page.strokes.isEmpty &&
            (spatialGrid.isEmpty || page.strokes.contains(where: { strokeIndicesByID[$0.id] == nil })) {
            rebuildStrokeIndex()
        }
        let source = note(at: first).flatMap { $0.noteCollapsed ? nil : $0.id }
        // Lasso geometry is exact, but only strokes whose padded bounds touch
        // the lasso's local rectangle can possibly be selected.
        var lassoCandidates = strokes(intersecting: selectionRect)
        if lassoCandidates.isEmpty && !page.strokes.isEmpty {
            rebuildStrokeIndex()
            lassoCandidates = strokes(intersecting: selectionRect)
        }
        diagnosticCandidateCount = lassoCandidates.count
        if diagnosticStart > 0 {
            diagnosticCandidateSamples = lassoCandidates.reduce(0) { $0 + $1.samples.count }
        }
        // V84 Sticky Note Lasso rule:
        // 1. Strictly inside an unfolded note -> select ONLY contents inside that note.
        // 2. Crossing the border of an unfolded note -> select ONLY that note (not its contents).
        let strictlyInsideNote: InkStroke? = source.flatMap { indexedStroke(withID: $0) }.flatMap { sheet in
            polygon.allSatisfy({ StickyNoteGeometry.contains($0, note: sheet) }) ? sheet : nil
        }
        var ids: Set<UUID>
        if let sheet = strictlyInsideNote {
            let internalInk = lassoCandidates.filter { $0.noteParent == sheet.id && filtered($0, lasso: true) }
            ids = SelectionGeometry.selectedIDs(in: internalInk,
                                                polygon: polygon, mode: lassoMode, includePen: true)
        } else {
            // Check if the lasso crosses the border of any unfolded note.
            let crossedNotes = noteIndices.reversed().compactMap { index -> InkStroke? in
                guard page.strokes.indices.contains(index) else { return nil }
                let sheet = page.strokes[index]
                guard sheet.isNote, filtered(sheet, lasso: true),
                      SelectionGeometry.intersectsNoteBorder(polygon, note: sheet) else { return nil }
                return sheet
            }
            if !crossedNotes.isEmpty {
                ids = Set(crossedNotes.map(\.id))
            } else {
                let paperStrokes = lassoCandidates.filter { stroke -> Bool in
                    guard !stroke.isNote, filtered(stroke, lasso: true) else { return false }
                    if stroke.noteParent == nil { return true }
                    // When Sticky Notes are excluded from Lasso filters, allow circling
                    // ink sitting on an unfolded note even if the loop crosses the note rim.
                    if !lassoIncludeNotes, let parentID = stroke.noteParent,
                       indexedStroke(withID: parentID)?.noteCollapsed == false {
                        return true
                    }
                    return false
                }
                ids = SelectionGeometry.selectedIDs(in: paperStrokes,
                                                    polygon: polygon, mode: lassoMode, includePen: true)
            }
        }
        if ids.isEmpty { clearSelection(); return }
        // V100 (#12): Lasso Normal-Mode Table Rule:
        // - If the table is the ONLY enclosed item -> select it in Normal Lasso mode (movable, no rotation).
        // - If any other item is also enclosed -> exclude all tables from the selection!
        let enclosedTables = ids.filter { indexedStroke(withID: $0)?.isTable == true }
        if !enclosedTables.isEmpty {
            if ids.count == 1, let singleTableID = enclosedTables.first,
               let td = indexedStroke(withID: singleTableID)?.tableData {
                selectedIDs = [singleTableID]
                selectionDirectShape = nil
                clippedHandleIndices = []
                selectionResize = false
                let b = td.bounds
                selectionPath = [
                    CGPoint(x: b.minX, y: b.minY),
                    CGPoint(x: b.maxX, y: b.minY),
                    CGPoint(x: b.maxX, y: b.maxY),
                    CGPoint(x: b.minX, y: b.maxY)
                ]
                lassoPoints.removeAll()
                updateSelectionOverlay()
                return
            } else {
                ids.subtract(enclosedTables)
                if ids.isEmpty { clearSelection(); return }
            }
        }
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
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
            let screenPt = CGPoint(x: pageFrame.minX + point.x * pageFrame.width,
                                   y: pageFrame.minY + point.y * pageFrame.height)
            if selectionResize {
                if hitTableResizeControl(at: screenPt, for: td) != nil { return true }
                return TableGeometry.hitTestLine(screenPoint: screenPt,
                                                 table: td,
                                                 pageFrame: pageFrame,
                                                 tolerancePt: 14)
            }
            // Normal Lasso mode for a single table: inside table bounds OR on any line!
            return td.bounds.contains(point) ||
                TableGeometry.hitTestLine(screenPoint: screenPt, table: td,
                                          pageFrame: pageFrame, tolerancePt: 14)
        }
        let inside = selectionPath.count >= 3 &&
            SelectionGeometry.containsRegion(point, polygon: selectionPath)
        if selectionResize { return inside }
        if selectionDirectShape == nil { return inside }
        return SelectionGeometry.hitEditableShape(point, strokes: selectedStrokes,
            radius: 10 / max(1, pageFrame.width)) != nil
    }

    private func clearLassoTransformPreview() {
        lassoTransformSwapFallbackWork?.cancel()
        lassoTransformSwapFallbackWork = nil
        lassoTransformSnapshotActive = false
        lassoTransformAwaitingSwap = false
        lassoTransformStartRefRect = .null
        lassoTransformSnapshotPaperRect = .null
        lassoDirectLiveStrokeID = nil
        lassoLiveSelectionTransform = false
        lassoTransformPreviewView.transform = .identity
        lassoTransformPreviewView.image = nil
        lassoTransformPreviewView.isHidden = true
    }

    private func referenceDirtyRect(for strokes: [InkStroke]) -> CGRect {
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        var unionRect = CGRect.null
        for stroke in strokes {
            let rect = dirtyRect(for: stroke, frame: refFrame)
            if !rect.isNull && !rect.isEmpty {
                unionRect = unionRect.isNull ? rect : unionRect.union(rect)
            }
        }
        return unionRect.isNull ? .null : unionRect.intersection(refFrame)
    }

    private func prepareSelectionTransformRaster() {
        clearLassoTransformPreview()
        var indices = Set<Int>()
        for id in selectedIDs {
            indices.formUnion(strokeIndices(of: id))
            indices.formUnion(strokeIndicesByNoteParent[id] ?? [])
        }
        transformPreviewIndices = indices.sorted()
        transformPreviewIDs = Set(transformPreviewIndices.compactMap { index in
            transformBefore.indices.contains(index) ? transformBefore[index].id : nil
        })
        transformPreviewIndicesByLayer = [[], [], [], []]
        for index in transformPreviewIndices where transformBefore.indices.contains(index) {
            transformPreviewIndicesByLayer[inkLayer(for: transformBefore[index])].append(index)
        }
        let frame = CGRect(origin: .zero, size: pageFrame.size)
        var sourceRect = CGRect.null
        for index in transformPreviewIndices where transformBefore.indices.contains(index) {
            let stroke = transformBefore[index]
            let bounds: CGRect
            if stroke.isNote {
                let note = StickyNoteGeometry.rect(stroke)
                bounds = CGRect(x: note.minX * frame.width, y: note.minY * frame.height,
                                width: note.width * frame.width, height: note.height * frame.height)
            } else if stroke.isImage {
                let corners = ImageGeometry.corners(of: stroke)
                let xs = corners.map(\.x), ys = corners.map(\.y)
                let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
                let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
                bounds = CGRect(x: minX * frame.width, y: minY * frame.height,
                                width: (maxX - minX) * frame.width, height: (maxY - minY) * frame.height)
            } else if let first = stroke.samples.first {
                var minX = CGFloat(first.x), maxX = CGFloat(first.x)
                var minY = CGFloat(first.y), maxY = CGFloat(first.y)
                for sample in stroke.samples.dropFirst() {
                    minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
                    minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
                }
                bounds = CGRect(x: minX * frame.width, y: minY * frame.height,
                                width: (maxX - minX) * frame.width,
                                height: (maxY - minY) * frame.height)
            } else { continue }
            let padding = max(64, inkPadding(for: stroke, frame: frame))
            sourceRect = sourceRect.isNull ? bounds.insetBy(dx: -padding, dy: -padding)
                : sourceRect.union(bounds.insetBy(dx: -padding, dy: -padding))
        }
        transformBackdropLayers = [nil, nil, nil, nil]
        transformBackdropRect = sourceRect.intersection(frame)
        transformBackdropReady = false
        transformDirtyRect = transformBackdropRect.isNull ? .null :
            transformBackdropRect.offsetBy(dx: pageFrame.minX, dy: pageFrame.minY)
        guard !transformBackdropRect.isNull, !transformBackdropRect.isEmpty else { return }
        if pencilKitProjection.superview != nil {
            // PencilKit already displays the live page beneath the selection
            // controls; no custom CGLayer backdrop is needed for transforms.
            transformBackdropReady = true
            let previewStrokes = transformPreviewIndices.compactMap { index -> InkStroke? in
                transformBefore.indices.contains(index) ? transformBefore[index] : nil
            }
            let startRefRect = referenceDirtyRect(for: previewStrokes)
            lassoTransformStartRefRect = startRefRect
            let isDirectHandle = !selectionResize && transformHandle != nil &&
                selectionDirectShape != nil
            let allOrdinaryInk = !previewStrokes.isEmpty && previewStrokes.allSatisfy {
                !$0.isNote && $0.noteParent == nil && !$0.isImage && !$0.isText
            }
            // V89: Never use stretched GPU bitmap snapshots during handle resize/stretch
            // when a Sticky Note or Text Box is selected — Sticky Note children, corner
            // rounding, and corner fold must stay crisp and undistorted, and Text Boxes
            // re-flow / clamp font size live. Translation/rotation drags keep 120fps GPU.
            let isHandleScaleDrag = transformHandle != nil && transformHandle != -1
            let hasNonScalableObject = previewStrokes.contains { $0.isNote || $0.isText }
            let canUseGPUSnapshot = !isDirectHandle && !previewStrokes.isEmpty &&
                dragSourceNoteID == nil && dropTargetNoteID == nil &&
                !(isHandleScaleDrag && hasNonScalableObject)
            if isDirectHandle, allOrdinaryInk, let directID = selectionDirectShape,
               previewStrokes.contains(where: { $0.id == directID }) {
                lassoDirectLiveStrokeID = directID
                let dirtyList = startRefRect.isNull ? nil : [startRefRect]
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            } else if canUseGPUSnapshot,
                      pageSize.width > 0, pageSize.height > 0,
                      !startRefRect.isNull, !startRefRect.isEmpty {
                let refSize = PencilKitProjectionView.referenceSize
                let paperRect = CGRect(
                    x: startRefRect.minX * pageSize.width / refSize.width,
                    y: startRefRect.minY * pageSize.height / refSize.height,
                    width: startRefRect.width * pageSize.width / refSize.width,
                    height: startRefRect.height * pageSize.height / refSize.height
                ).intersection(CGRect(origin: .zero, size: pageSize))
                if !paperRect.isNull && paperRect.width >= 1 && paperRect.height >= 1 {
                    let screenScale = window?.screen.scale ?? UIScreen.main.scale
                    let targetScale = screenScale * max(1, zoom) * 1.15
                    let maxDimScale = 2400 / max(paperRect.width, paperRect.height)
                    let maxPixelScale = sqrt(6_000_000 / max(1, paperRect.width * paperRect.height))
                    let renderScale = max(1, min(targetScale, min(maxDimScale, maxPixelScale)))
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = renderScale
                    format.opaque = false
                    let paperFrame = CGRect(origin: .zero, size: pageSize)
                    let renderer = UIGraphicsImageRenderer(size: paperRect.size, format: format)
                    let image = renderer.image { rendererContext in
                        let ctx = rendererContext.cgContext
                        ctx.translateBy(x: -paperRect.minX, y: -paperRect.minY)
                        for layer in 0...3 {
                            for index in orderedLayerIndices(transformPreviewIndicesByLayer[layer], layer: layer)
                                where transformBefore.indices.contains(index) {
                                renderInk(transformBefore[index], in: ctx, frame: paperFrame,
                                          preview: false, stage: .selection)
                            }
                        }
                    }
                    lassoTransformClipContainer.frame = CGRect(origin: .zero, size: pageSize)
                    lassoTransformPreviewView.transform = .identity
                    lassoTransformPreviewView.frame = paperRect
                    lassoTransformPreviewView.image = image
                    lassoTransformPreviewView.isHidden = false
                    lassoTransformSnapshotPaperRect = paperRect
                    lassoTransformSnapshotActive = true
                    let dirtyList = [startRefRect]
                    syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                }
            } else if !previewStrokes.isEmpty {
                // V92: Live Retina vector transform for Sticky Note & Text Box handle resizing
                // and note-child drags in Unified Layer 1 (zero mid-drag tile re-bakes!).
                lassoLiveSelectionTransform = true
                let dirtyList = startRefRect.isNull ? nil : [startRefRect]
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            }
            return
        }

        let normalizedBackdrop = CGRect(
            x: transformBackdropRect.minX / frame.width,
            y: transformBackdropRect.minY / frame.height,
            width: transformBackdropRect.width / frame.width,
            height: transformBackdropRect.height / frame.height)
        let backdropStrokes = strokes(intersecting: normalizedBackdrop)
        var candidateIDs = Set(backdropStrokes.map(\.id))
        for stroke in backdropStrokes {
            if let parent = stroke.noteParent { candidateIDs.insert(parent) }
        }
        var candidateIndices: [Int] = []
        for id in candidateIDs { candidateIndices.append(contentsOf: strokeIndicesByID[id] ?? []) }
        candidateIndices = Array(Set(candidateIndices)).sorted()
        var indicesByLayer: [[Int]] = [[], [], [], []]
        for index in candidateIndices where page.strokes.indices.contains(index) {
            let stroke = transformBefore[index]
            guard !transformPreviewIDs.contains(stroke.id),
                  !(stroke.noteParent.map { selectedIDs.contains($0) } ?? false) else { continue }
            indicesByLayer[min(3, max(0, inkLayer(for: stroke)))].append(index)
        }

        let scale = cacheScale(for: transformBackdropRect.size)
        let localFrame = frame
        for layerIndex in 0...3 where !indicesByLayer[layerIndex].isEmpty {
            guard let layer = makeInkLayer(size: transformBackdropRect.size, scale: scale),
                  let bitmap = layer.context else { return }
            prepareInkContext(bitmap)
            bitmap.saveGState()
            bitmap.translateBy(x: -transformBackdropRect.minX,
                               y: -transformBackdropRect.minY)
            bitmap.clip(to: transformBackdropRect)
            for index in orderedLayerIndices(indicesByLayer[layerIndex], layer: layerIndex) {
                guard transformBefore.indices.contains(index) else { continue }
                renderInk(transformBefore[index], in: bitmap, frame: localFrame,
                          preview: false, stage: .selectionBackdrop)
            }
            bitmap.restoreGState()
            transformBackdropLayers[layerIndex] = layer
        }
        transformBackdropReady = true
    }

    /// Resolve an immutable gesture-start stroke by its indexed slot. The page
    /// keeps the same array order/count throughout a transform, so this avoids
    /// rescanning the whole document from the touch-update path.
    private func transformSourceStroke(withID id: UUID) -> InkStroke? {
        guard let index = strokeIndex[id], transformBefore.indices.contains(index),
              transformBefore[index].id == id else { return nil }
        return transformBefore[index]
    }

    private func startSelectionTransform(_ touch: UITouch, at screenPoint: CGPoint) -> Bool {
        guard activePencil == nil || activePencil === touch,
              transformTouch == nil, fingers.isEmpty,
              textSelectionMode != .textEdit, editingTextStrokeID == nil,
              !selectedIDs.isEmpty,
              let bounds = SelectionGeometry.bounds(of: selectedStrokes) else { return false }
        var directHandles: [CGPoint] = []
        if let id = selectionDirectShape, let stroke = indexedStroke(withID: id) {
            let anchors: [CGPoint]
            if let shape = stroke.shape {
                anchors = shape.editHandles()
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
        dynamicPointInsertedInGesture = false
        dynamicPreInsertBefore = nil
        // V97 (#15): Dynamic Curve ("+" handle or direct contour drag inserts a new point)
        // and Dynamic Elbow (direct segment drag splits into a new 90° bend).
        if transformHandle == nil, !selectionResize,
           let directID = selectionDirectShape,
           let directIdx = indexOfStroke(withID: directID),
           let directShape = page.strokes[directIdx].shape {
            if directShape.kind == .dynamicCurve {
                let plusList = DynamicCurveGeometry.curvePlusHandles(
                    controlPoints: directShape.vertices, paperRect: pageFrame)
                let plusReach: CGFloat = touch.type == .pencil ? 17 : 22
                var hitPlus: (insertIndex: Int, point: CGPoint)?
                var bestPlusDist = plusReach
                for item in plusList {
                    let sPt = selectionOverlay.screen(item.point)
                    let d = hypot(sPt.x - screenPoint.x, sPt.y - screenPoint.y)
                    if d < bestPlusDist {
                        bestPlusDist = d
                        hitPlus = item
                    }
                }
                if let hitPlus {
                    dynamicPreInsertBefore = page.strokes
                    var updated = directShape
                    let insertAt = min(updated.vertices.count, max(1, hitPlus.insertIndex))
                    updated.vertices.insert(hitPlus.point, at: insertAt)
                    updated.start = updated.vertices.first ?? hitPlus.point
                    updated.end = updated.vertices.last ?? hitPlus.point
                    page.strokes[directIdx].setShape(updated)
                    transformHandle = insertAt
                    dynamicPointInsertedInGesture = true
                } else {
                    let ptNorm = normalized(screenPoint)
                    let maxNormDist = (touch.type == .pencil ? 13 : 16) / max(1, pageFrame.width)
                    let insertion = DynamicCurveGeometry.nearestCurveInsertionIndex(
                        controlPoints: directShape.vertices, to: ptNorm)
                    if insertion.distance <= maxNormDist {
                        dynamicPreInsertBefore = page.strokes
                        var updated = directShape
                        let insertAt = min(updated.vertices.count, max(1, insertion.insertIndex))
                        updated.vertices.insert(ptNorm, at: insertAt)
                        updated.start = updated.vertices.first ?? ptNorm
                        updated.end = updated.vertices.last ?? ptNorm
                        page.strokes[directIdx].setShape(updated)
                        transformHandle = insertAt
                        dynamicPointInsertedInGesture = true
                    }
                }
            } else if directShape.kind == .dynamicElbow {
                let ptNorm = normalized(screenPoint)
                let maxNormDist = (touch.type == .pencil ? 13 : 16) / max(1, pageFrame.width)
                if let split = DynamicCurveGeometry.insertElbowGrip(
                    corners: directShape.vertices,
                    at: ptNorm,
                    maxDistance: maxNormDist) {
                    dynamicPreInsertBefore = page.strokes
                    var updated = directShape
                    updated.vertices = split.corners
                    updated.start = updated.vertices.first ?? updated.start
                    updated.end = updated.vertices.last ?? updated.end
                    page.strokes[directIdx].setShape(updated)
                    transformHandle = split.gripIndex
                    dynamicPointInsertedInGesture = true
                }
            }
        }
        let rotate = selectedStrokes.contains(where: { $0.isNote }) ? nil :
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
        let onSelectedInk = SelectionGeometry.hit(point, strokes: selectedStrokes,
            radius: 9 / max(1, pageFrame.width), includePen: true) != nil
        // V85 (#4): Allow grabbing selection handles, rotation knob, or off-paper
        // ink anywhere inside canvasRect (not restricted strictly to paper bounds).
        guard canvasRect.contains(screenPoint) || transformHandle != nil || transformRotation else { return false }
        // V85 (#7): In Edit Points mode, dragging inside a closed shape's
        // interior is ONLY allowed when fill opacity >= 10%; unfilled shapes
        // must be grabbed on their actual painted stroke or a point handle.
        let filledClosed = selectedStrokes.contains {
            $0.appearance.fillOpacity >= 0.1 && SelectionGeometry.isClosedShape($0)
        }
        let canDragInside = selectionResize || selectionDirectShape == nil || filledClosed
        let directInkDrag = selectionDirectShape != nil &&
            SelectionGeometry.hitEditableShape(point, strokes: selectedStrokes,
                radius: 10 / max(1, pageFrame.width)) != nil
        guard transformHandle != nil || transformRotation ||
              (canDragInside && insidePath) || (onSelectedInk && insidePath) || directInkDrag else {
            return false
        }
        // Freeze the page raster for the duration of this live edit; a pending
        // viewport bake must not consume partially transformed model strokes.
        transformTouch = touch
        transformStart = normalized(screenPoint)
        transformStartScreenPoint = screenPoint
        transformLastScreenPoint = screenPoint
        transformHadSignificantMotion = false
        transformBefore = page.strokes
        let primaryIndex = selectedIDs.compactMap { strokeIndex[$0] }
            .filter { transformBefore.indices.contains($0) }
            .min()
        transformPrimarySource = primaryIndex.map { transformBefore[$0] }
        prepareSelectionTransformRaster()
        transformBounds = bounds
        transformPathSnapshot = selectionPath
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
        let alignEnabled = (original.tool == .drawShape && penSettings.options(.shape).alignShapes) ||
            (original.tool == .fineliner && penSettings.options(.main).alignShapes)
        let handleCanSnap: Bool
        switch shape.kind {
        case .line: handleCanSnap = handle == 0 || handle == 1
        case .curve: handleCanSnap = handle == 0 || handle == 2
        case .polyline:
            handleCanSnap = !shape.isClosed && (handle == 0 || handle == shape.vertices.count - 1)
        case .dynamicCurve, .dynamicElbow, .rectangle, .circle, .ellipse:
            handleCanSnap = false
        }
        let canSnap = shape.kind.supportsShapeSnapping && alignEnabled && handleCanSnap
        let targetFamily: PenFamily = original.tool == .drawShape ? .shape : .main
        let connectedLineStart: CGPoint? = shape.kind == .line
            ? (handle == 0 ? shape.end : shape.start) : nil
        let twoSegmentOtherEnd: CGPoint? = (shape.kind == .polyline && !shape.isClosed && shape.vertices.count == 3)
            ? (handle == 0 ? shape.vertices[2] : shape.vertices[0]) : nil
        var locked: CGPoint? = canSnap ? latchedSnap(to: point, radius: 22) : nil
        if let candidate = locked {
            if let other = connectedLineStart,
               isAnchorBlockedByConnectedLine(candidate, connectedStart: other,
                                              excludingCurrent: false, excludingIDs: selectedIDs) {
                locked = nil
            } else if let other = twoSegmentOtherEnd,
                      hypot(candidate.x - other.x, (candidate.y - other.y) * InkGeometry.pageAspect) <
                        15 / max(1, pageFrame.width) {
                locked = nil
            }
        }
        let snapped = canSnap ? (locked ?? nearestShapeAnchor(to: point,
            excludingCurrent: false, excludingIDs: selectedIDs, family: targetFamily,
            connectedLineStart: connectedLineStart, excludingAnchor: twoSegmentOtherEnd)) : nil
        reportSnap(snapped, tip: point)
        var target = snapped ?? point
        let aspect = InkGeometry.pageAspect
        switch shape.kind {
        case .line:
            let fixed = handle == 0 ? shape.end : shape.start
            // Existing endpoint anchors win; otherwise ALWAYS snap in 45° steps
            // across Main Pen, Draw Shape, and Highlighter lines.
            if snapped == nil {
                target = snappedLineEnd(from: fixed, toward: target, touch: touch)
            } else { angleSnapDirection = nil }
            if handle == 0 { shape.start = target } else { shape.end = target }
        case .curve:
            if handle == 0 { shape.start = target }
            else if handle == 1 { shape.middle = target }
            else { shape.end = target }
        case .circle, .ellipse:
            guard let corners = shape.frameCorners(), corners.count == 4 else { break }
            let rot = shape.kind == .ellipse ? shape.rotation : 0
            let ux = cos(rot), uy = sin(rot)
            let vx = -uy, vy = ux
            let (oldRx, oldRy) = shape.radialSemiAxes()
            if handle < 4 {
                // V84: Corner handles scale BOTH circles and ovals strictly
                // proportionally about the opposite corner and mirror cleanly.
                let opposite = corners[(handle + 2) % 4]
                let dx = target.x - opposite.x
                let dy = (target.y - opposite.y) * aspect
                let projU = dx * ux + dy * uy
                let projV = dx * vx + dy * vy
                let signU: CGFloat = projU >= 0 ? 1 : -1
                let signV: CGFloat = projV >= 0 ? 1 : -1
                let oldW = max(0.002, oldRx * 2)
                let oldH = max(0.002, oldRy * 2)
                let minScale = 0.004 / min(oldW, oldH)
                let scale = max(minScale,
                                (abs(projU) * oldW + abs(projV) * oldH) / (oldW * oldW + oldH * oldH))
                let newRx = max(0.002, oldRx * scale)
                let newRy = max(0.002, oldRy * scale)
                let cx = opposite.x + ux * (signU * newRx) + vx * (signV * newRy)
                let cy = opposite.y + (uy * (signU * newRx) + vy * (signV * newRy)) / aspect
                shape.start = CGPoint(x: cx, y: cy)
                if shape.kind == .circle {
                    shape.end = CGPoint(x: cx + newRx, y: cy)
                } else {
                    shape.end = CGPoint(x: cx + newRx, y: cy + newRy / aspect)
                }
            } else {
                // Edge midpoints: 4=top(-v), 5=right(+u), 6=bottom(+v), 7=left(-u).
                // V84: Allow unrestricted mirroring/flipping past the opposite side.
                let isHorizontal = (handle == 5 || handle == 7)
                let dirSign: CGFloat = (handle == 5 || handle == 6) ? 1 : -1
                if isHorizontal {
                    let anchorX = shape.start.x - ux * (dirSign * oldRx)
                    let anchorY = shape.start.y - uy * (dirSign * oldRx) / aspect
                    let proj = (target.x - anchorX) * ux + (target.y - anchorY) * aspect * uy
                    let magnitude = max(0.004, abs(proj))
                    let effSign: CGFloat = proj >= 0 ? 1 : -1
                    let newRx = magnitude * 0.5
                    let cx = anchorX + ux * (effSign * newRx)
                    let cy = anchorY + uy * (effSign * newRx) / aspect
                    shape.start = CGPoint(x: cx, y: cy)
                    if shape.kind == .circle {
                        if abs(newRx - oldRy) > 0.002 {
                            shape.kind = .ellipse
                            shape.end = CGPoint(x: cx + newRx, y: cy + oldRy / aspect)
                        } else {
                            shape.end = CGPoint(x: cx + newRx, y: cy)
                        }
                    } else {
                        shape.end = CGPoint(x: cx + newRx, y: cy + oldRy / aspect)
                    }
                } else {
                    let anchorX = shape.start.x - vx * (dirSign * oldRy)
                    let anchorY = shape.start.y - vy * (dirSign * oldRy) / aspect
                    let proj = (target.x - anchorX) * vx + (target.y - anchorY) * aspect * vy
                    let magnitude = max(0.004, abs(proj))
                    let effSign: CGFloat = proj >= 0 ? 1 : -1
                    let newRy = magnitude * 0.5
                    let cx = anchorX + vx * (effSign * newRy)
                    let cy = anchorY + vy * (effSign * newRy) / aspect
                    shape.start = CGPoint(x: cx, y: cy)
                    if shape.kind == .circle {
                        if abs(newRy - oldRx) > 0.002 {
                            shape.kind = .ellipse
                            shape.end = CGPoint(x: cx + oldRx, y: cy + newRy / aspect)
                        } else {
                            shape.end = CGPoint(x: cx + newRy, y: cy)
                        }
                    } else {
                        shape.end = CGPoint(x: cx + oldRx, y: cy + newRy / aspect)
                    }
                }
            }
        case .rectangle:
            let baseCorners = shape.normalizedCorners()
            guard baseCorners.count == 4 else { break }
            shape.corners = baseCorners
            let originalU = CGPoint(x: baseCorners[1].x - baseCorners[0].x,
                                    y: (baseCorners[1].y - baseCorners[0].y) * aspect)
            let lenU = max(0.00001, hypot(originalU.x, originalU.y))
            let ux = originalU.x / lenU, uy = originalU.y / lenU
            let originalV = CGPoint(x: baseCorners[3].x - baseCorners[0].x,
                                    y: (baseCorners[3].y - baseCorners[0].y) * aspect)
            let lenV = max(0.00001, hypot(originalV.x, originalV.y))
            let vx = originalV.x / lenV, vy = originalV.y / lenV
            if handle < 4 {
                let opposite = baseCorners[(handle + 2) % 4]
                let diagonal = CGPoint(x: target.x - opposite.x,
                                       y: (target.y - opposite.y) * aspect)
                let u = diagonal.x * ux + diagonal.y * uy
                let v = diagonal.x * -uy + diagonal.y * ux
                let alongU = CGPoint(x: ux * u, y: uy * u / aspect)
                let alongV = CGPoint(x: -uy * v, y: ux * v / aspect)
                shape.corners[handle] = target
                shape.corners[(handle + 2) % 4] = opposite
                let next = handle.isMultiple(of: 2) ? alongV : alongU
                let previous = handle.isMultiple(of: 2) ? alongU : alongV
                shape.corners[(handle + 1) % 4] = CGPoint(x: opposite.x + next.x,
                                                            y: opposite.y + next.y)
                shape.corners[(handle + 3) % 4] = CGPoint(x: opposite.x + previous.x,
                                                            y: opposite.y + previous.y)
                shape.start = opposite; shape.end = target
            } else {
                // Mid-edge stretch: 4=top(0-1), 5=right(1-2), 6=bottom(2-3), 7=left(3-0).
                let minSpan: CGFloat = 0.004
                switch handle {
                case 4: // top edge moves along -v relative to bottom edge (3, 2)
                    let dx = target.x - baseCorners[3].x, dy = (target.y - baseCorners[3].y) * aspect
                    let span = min(-minSpan, dx * vx + dy * vy)
                    let shift = CGPoint(x: vx * span, y: vy * span / aspect)
                    shape.corners[0] = CGPoint(x: baseCorners[3].x + shift.x, y: baseCorners[3].y + shift.y)
                    shape.corners[1] = CGPoint(x: baseCorners[2].x + shift.x, y: baseCorners[2].y + shift.y)
                case 6: // bottom edge moves along +v relative to top edge (0, 1)
                    let dx = target.x - baseCorners[0].x, dy = (target.y - baseCorners[0].y) * aspect
                    let span = max(minSpan, dx * vx + dy * vy)
                    let shift = CGPoint(x: vx * span, y: vy * span / aspect)
                    shape.corners[3] = CGPoint(x: baseCorners[0].x + shift.x, y: baseCorners[0].y + shift.y)
                    shape.corners[2] = CGPoint(x: baseCorners[1].x + shift.x, y: baseCorners[1].y + shift.y)
                case 5: // right edge moves along +u relative to left edge (0, 3)
                    let dx = target.x - baseCorners[0].x, dy = (target.y - baseCorners[0].y) * aspect
                    let span = max(minSpan, dx * ux + dy * uy)
                    let shift = CGPoint(x: ux * span, y: uy * span / aspect)
                    shape.corners[1] = CGPoint(x: baseCorners[0].x + shift.x, y: baseCorners[0].y + shift.y)
                    shape.corners[2] = CGPoint(x: baseCorners[3].x + shift.x, y: baseCorners[3].y + shift.y)
                default: // 7: left edge moves along -u relative to right edge (1, 2)
                    let dx = target.x - baseCorners[1].x, dy = (target.y - baseCorners[1].y) * aspect
                    let span = min(-minSpan, dx * ux + dy * uy)
                    let shift = CGPoint(x: ux * span, y: uy * span / aspect)
                    shape.corners[0] = CGPoint(x: baseCorners[1].x + shift.x, y: baseCorners[1].y + shift.y)
                    shape.corners[3] = CGPoint(x: baseCorners[2].x + shift.x, y: baseCorners[2].y + shift.y)
                }
                shape.start = shape.corners[0]
                shape.end = shape.corners[2]
            }
        case .polyline:
            if shape.vertices.indices.contains(handle) {
                let last = shape.vertices.count - 1
                let wasClosed = shape.isClosed
                let hasTwoNeighbors = wasClosed || (handle > 0 && handle < last)
                var snappedToClosure = false
                if !wasClosed && (handle == 0 || handle == last) && shape.vertices.count >= 3 {
                    let other = shape.vertices[handle == 0 ? last : 0]
                    let distance = hypot((target.x - other.x) * pageFrame.width,
                                         (target.y - other.y) * pageFrame.height)
                    if distance < 19 {
                        target = other
                        snappedToClosure = true
                        reportSnap(other)
                    }
                }
                // V84: Any vertex connected to two neighbors must NOT angle-snap.
                if !hasTwoNeighbors && snapped == nil && !snappedToClosure && shape.vertices.count >= 2 {
                    let referenceIndex = handle > 0 ? (handle - 1) : 1
                    if shape.vertices.indices.contains(referenceIndex) {
                        target = snappedLineEnd(from: shape.vertices[referenceIndex],
                                                toward: target, touch: touch)
                    }
                } else {
                    angleSnapDirection = nil
                }
                shape.vertices[handle] = target
                if wasClosed && handle == 0 && last > 0 {
                    shape.vertices[last] = target
                }
                shape.start = shape.vertices.first ?? target
                shape.end = shape.vertices.last ?? target
            }
        case .dynamicCurve:
            // V97 (#15): Dynamic Curve vertex drag with silent snapping (NO merge, NO Pencil haptics).
            if shape.vertices.indices.contains(handle) {
                let isEndpoint = (handle == 0 || handle == shape.vertices.count - 1)
                let snapPt: CGPoint? = isEndpoint
                    ? DynamicCurveGeometry.snapEndpoint(
                        for: point, excluding: original.id, in: page.strokes,
                        paperWidth: pageFrame.width, screenTolerance: 14)
                    : nil
                let dest = snapPt ?? point
                shape.vertices[handle] = dest
                shape.start = shape.vertices.first ?? dest
                shape.end = shape.vertices.last ?? dest
            }
        case .dynamicElbow:
            // V97 (#15): Dynamic Elbow handles: [Start, intermediate pill grips..., End].
            // Endpoints snap silently to existing elements/points (NO merge, NO Pencil haptics).
            let grips = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices)
            if grips.indices.contains(handle) {
                if let segIdx = grips[handle].segmentIndex {
                    let updatedVerts = DynamicCurveGeometry.moveElbowSegmentGrip(
                        corners: shape.vertices, segmentIndex: segIdx, to: point)
                    shape.vertices = updatedVerts
                    shape.start = updatedVerts.first ?? shape.start
                    shape.end = updatedVerts.last ?? shape.end
                } else {
                    let isEnd = (handle == grips.count - 1 && handle > 0)
                    let snapPt = DynamicCurveGeometry.snapEndpoint(
                        for: point, excluding: original.id, in: page.strokes,
                        paperWidth: pageFrame.width, screenTolerance: 14)
                    let dest = snapPt ?? point
                    let updatedVerts = DynamicCurveGeometry.moveElbowEndpoint(
                        corners: shape.vertices, isEnd: isEnd, to: dest)
                    shape.vertices = updatedVerts
                    shape.start = updatedVerts.first ?? dest
                    shape.end = updatedVerts.last ?? dest
                }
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
        let screenLoc = touch.location(in: self)
        transformLastScreenPoint = screenLoc
        if hypot(screenLoc.x - transformStartScreenPoint.x,
                 screenLoc.y - transformStartScreenPoint.y) >= 7 {
            transformHadSignificantMotion = true
        }
        let point = normalized(screenLoc)
        let delta = CGPoint(x: point.x - transformStart.x, y: point.y - transformStart.y)
        let frame = transformPathSnapshot
        let center = frame.count == 4 ? CGPoint(
            x: (frame[0].x + frame[2].x) / 2,
            y: (frame[0].y + frame[2].y) / 2) :
            CGPoint(x: transformBounds.midX, y: transformBounds.midY)
        var angle: CGFloat = 0
        var rotate = transformRotation
        if touch.type == .pencil, pencilRotationEnabled,
           !selectedStrokes.contains(where: { $0.isNote }), transformHandle == nil,
           !transformRotation, let previous = lastPencilRoll, #available(iOS 17.5, *) {
            let now = touch.rollAngle
            accumulatedRoll += atan2(sin(now - previous), cos(now - previous))
            lastPencilRoll = now
            if !barrelRotationActive && abs(accumulatedRoll) >= .pi / 2 {
                barrelRotationActive = true // A deliberate 90° roll arms rotation.
                barrelRotationOriginRoll = accumulatedRoll
                barrelRotationHasMovedOffStart = false
                emitCanvasSnapFeedback(at: touch.location(in: self), pathCompleted: false, isPencil: true)
            }
            if barrelRotationActive {
                // V87 (#4): Flip barrel rotation direction back so rolling Pencil
                // right rotates the selection right, continuous across 0°, and
                // rotate around the exact Apple Pencil touch point.
                let signedBeyond = accumulatedRoll - barrelRotationOriginRoll
                if abs(signedBeyond) > 0.18 { barrelRotationHasMovedOffStart = true }
                rotate = true
                angle = -signedBeyond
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
            let base: CGFloat
            if selectionResize {
                // V84: Resize mode snaps ONLY to the Resize bounding box's own
                // screen-aligned 45° steps, never to the rotated contents inside.
                base = frame.count == 4 ? atan2(
                    (frame[1].y - frame[0].y) * InkGeometry.pageAspect,
                    frame[1].x - frame[0].x) : 0
            } else if let shapeAngle = transformPrimarySource?.shape?.worldRotationAngle() {
                base = shapeAngle
            } else {
                let reference = transformPrimarySource?.shape?.corners
                let axes = reference?.count == 4 ? (reference ?? frame) : frame
                base = axes.count == 4 ? atan2(
                    (axes[1].y - axes[0].y) * InkGeometry.pageAspect,
                    axes[1].x - axes[0].x) : 0
            }
            let sector = Int(((base + angle) / step).rounded())
            let nearest = CGFloat(sector) * step - base
            // Skip snapping only before first leaving the start threshold; once
            // moved off start, returning to 0° snaps normally with haptic click.
            if (!barrelRotationActive || barrelRotationHasMovedOffStart) &&
               abs(angle - nearest) < 0.12 {
                angle = nearest
                if lastRotationSnap != sector {
                    lastRotationSnap = sector
                    emitCanvasSnapFeedback(at: touch.location(in: self),
                                           pathCompleted: false,
                                           isPencil: touch.type == .pencil,
                                           minInterval: 0.32)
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
            let noteOnlyResize = !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isNote)
            let textOnlyResize = !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isText) &&
                textSelectionMode != .textBoxEdit
            if handle < 4 && !noteOnlyResize { // Corners keep aspect ratio about their opposite corner.
                let ux = (hiU - loU) / width
                let vy = (hiV - loV) / height
                // Project the finger delta onto the diagonal. Switching
                // dominant axes mid-drag produces a visible size jump.
                var ratio = max(0.04, (ux * width * width + vy * height * height) /
                    (width * width + height * height))
                // V91 (#36) + V92: Compute 1...100 pt font clamp ratios strictly from
                // immutable `transformBefore` (NEVER from already-mutated `page.strokes`!)
                // so General Resize of Text Boxes NEVER flickers or oscillates mid-drag!
                if textOnlyResize {
                    var minAllowed: CGFloat = 0.04
                    var maxAllowed: CGFloat = 100.0
                    for idx in transformPreviewIndices where transformBefore.indices.contains(idx) {
                        let s = transformBefore[idx]
                        guard selectedIDs.contains(s.id) else { continue }
                        let fs = CGFloat(max(1, s.textData?.formatting.fontSize ?? TextToolPreferences.defaultFontSize))
                        minAllowed = max(minAllowed, CGFloat(TextToolPreferences.minFontSize) / fs)
                        maxAllowed = min(maxAllowed, CGFloat(TextToolPreferences.maxFontSize) / fs)
                    }
                    if minAllowed <= maxAllowed {
                        ratio = max(minAllowed, min(maxAllowed, ratio))
                    }
                }
                if [0, 3].contains(handle) { loU = width * (1 - ratio) }
                else { hiU = width * ratio }
                if [0, 1].contains(handle) { loV = height * (1 - ratio) }
                else { hiV = height * ratio }
            } else if noteOnlyResize {
                // V85 (#15): Enforce the exact same minimum Sticky Note size on
                // BOTH corner handles (0...3) AND edge handles (4...7).
                let minSize: CGFloat = 0.04
                if hiU - loU < minSize {
                    if [0, 3, 6].contains(handle) { loU = hiU - minSize }
                    else if [1, 2, 7].contains(handle) { hiU = loU + minSize }
                }
                if hiV - loV < minSize {
                    if [0, 1, 4].contains(handle) { loV = hiV - minSize }
                    else if [2, 3, 5].contains(handle) { hiV = loV + minSize }
                }
            } else {
                // Prevent mid-edge handles from collapsing or inverting shapes/images.
                let minSpan: CGFloat = 0.015
                if hiU - loU < minSpan {
                    if handle == 6 { loU = hiU - minSpan } else if handle == 7 { hiU = loU + minSpan }
                }
                if hiV - loV < minSpan {
                    if handle == 4 { loV = hiV - minSpan } else if handle == 5 { hiV = loV + minSpan }
                }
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
            // V87 (#4): Apple Pencil barrel rotation pivots around the exact
            // Pencil contact point (`transformStart` -> `point`), whereas the
            // Resize rotation knob pivots around the selection center.
            let rotationPivot = barrelRotationActive ? transformStart : center
            let ox = p.x - rotationPivot.x
            let oy = (p.y - rotationPivot.y) * InkGeometry.pageAspect
            let translationX: CGFloat = transformRotation ? 0 : delta.x
            let translationY: CGFloat = transformRotation ? 0 : delta.y
            let rotatedX: CGFloat = ox * cos(angle) - oy * sin(angle)
            let rotatedY: CGFloat = ox * sin(angle) + oy * cos(angle)
            let x: CGFloat = rotationPivot.x + translationX + rotatedX
            let y: CGFloat = rotationPivot.y + translationY + rotatedY / InkGeometry.pageAspect
            return CGPoint(x: x, y: y)
        }
        let directHandle = !selectionResize && transformHandle != nil && selectionDirectShape != nil
        var closingTarget: CGPoint?
        mergingFragment = nil
        if directHandle, let handle = transformHandle, let id = selectionDirectShape,
           let source = transformSourceStroke(withID: id),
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
                    // A second erased contour may contribute either of its
                    // endpoints. Attach the two chains as ONE fragment.
                    let reach: CGFloat = lastSnapAnchor == nil ? 15 : 25
                    for candidate in page.strokes where candidate.id != id &&
                        candidate.wasShapeFragment && !candidate.isClosedFragment {
                        for end in [0, candidate.samples.count - 1] where end >= 0 {
                            let anchor = candidate.samples[end].point
                            if hypot((point.x - anchor.x) * pageFrame.width,
                                     (point.y - anchor.y) * pageFrame.height) < reach {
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
           transformSourceStroke(withID: id)?.wasShapeFragment == true {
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
               let oldNote = transformSourceStroke(withID: parentID) {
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
            // V91 (#30): Single-TextBox "Textfeld bearbeiten" left/right width handles [6, 7]:
            // Adjust box width along rotated local X axis, clamp >= square height
            // (so the box can shrink to 1:1 square), keep opposite edge & top edge anchored.
            if textSelectionMode == .textBoxEdit, selectionResize,
               let handle = transformHandle, (handle == 6 || handle == 7), !rotate,
               original.isText, let data = original.textData {
                let refBox = TextBoxGeometry.referenceBox(of: original)
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let deltaRefX = delta.x * TextBoxGeometry.referenceWidth
                let deltaRefY = delta.y * refH
                let ux = cos(refBox.angle), uy = sin(refBox.angle)
                let vx = -uy, vy = ux
                let deltaU = deltaRefX * ux + deltaRefY * uy
                let minW = TextBoxGeometry.minimumSquareWidthRef(for: data)
                let newW: CGFloat
                let shiftCenterU: CGFloat
                if handle == 6 {
                    // Left edge moves; right edge remains anchored.
                    newW = max(minW, refBox.widthRef - deltaU)
                    shiftCenterU = (refBox.widthRef - newW) * 0.5
                } else {
                    // Right edge moves; left edge remains anchored.
                    newW = max(minW, refBox.widthRef + deltaU)
                    shiftCenterU = (newW - refBox.widthRef) * 0.5
                }
                let newH = TextBoxGeometry.measureHeightRef(data: data, widthRef: newW)
                // Keep top edge anchored while height grows/shrinks downward along local +v.
                let shiftCenterV = (newH - refBox.heightRef) * 0.5
                let newCenterRef = CGPoint(
                    x: refBox.centerRef.x + ux * shiftCenterU + vx * shiftCenterV,
                    y: refBox.centerRef.y + uy * shiftCenterU + vy * shiftCenterV)
                let newCenterNorm = CGPoint(x: newCenterRef.x / TextBoxGeometry.referenceWidth,
                                            y: newCenterRef.y / refH)
                return TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: newCenterNorm, widthRef: newW, heightRef: newH,
                    angle: refBox.angle, on: original)
            }
            // V93: General Resize mode with Text Boxes (single, multi-select, or mixed):
            // Measure and anchor against `visualBoundsNormalized(of: original)` — the EXACT
            // same tight glyph bounds that built `frame`! Mapping the visual center inside
            // [loU, hiU] x [loV, hiV] and reconstructing `newBoxCenter = newVisCenter +
            // actualScale * (oldBoxCenter - oldVisCenter)` eliminates all drift/slide!
            if selectionResize, let handle = transformHandle, !rotate,
               original.isText, var data = original.textData {
                let refBox = TextBoxGeometry.referenceBox(of: original)
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let oldCenterNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                            y: refBox.centerRef.y / refH)
                var newW = refBox.widthRef
                var newH = refBox.heightRef
                var actualScale: CGFloat = 1.0
                if handle < 4 {
                    let ratio = max(0.04, abs(scaleX))
                    let oldFontSize = CGFloat(max(1, data.formatting.fontSize))
                    let clampedInt = max(TextToolPreferences.minFontSize,
                                         min(TextToolPreferences.maxFontSize,
                                             Int((oldFontSize * ratio).rounded())))
                    actualScale = CGFloat(clampedInt) / oldFontSize
                    data.formatting.fontSize = clampedInt
                    let minFloor = max(4, TextBoxGeometry.singleLineBoxHeightRef(for: data.formatting) * 0.5)
                    newW = max(minFloor, refBox.widthRef * actualScale)
                    newH = TextBoxGeometry.measureHeightRef(data: data, widthRef: newW)
                }
                let newCenterNorm: CGPoint
                if frame.count == 4 {
                    let visRect = TextBoxGeometry.visualBoundsNormalized(of: original)
                    let visCorners = [
                        CGPoint(x: visRect.minX, y: visRect.minY),
                        CGPoint(x: visRect.maxX, y: visRect.minY),
                        CGPoint(x: visRect.maxX, y: visRect.maxY),
                        CGPoint(x: visRect.minX, y: visRect.maxY)
                    ]
                    var minOldU = CGFloat.greatestFiniteMagnitude
                    var maxOldU = -CGFloat.greatestFiniteMagnitude
                    var minOldV = CGFloat.greatestFiniteMagnitude
                    var maxOldV = -CGFloat.greatestFiniteMagnitude
                    for c in visCorners {
                        let px = c.x - origin.x
                        let py = c.y * aspect - origin.y
                        let u = px * unitU.x + py * unitU.y
                        let v = px * unitV.x + py * unitV.y
                        minOldU = min(minOldU, u); maxOldU = max(maxOldU, u)
                        minOldV = min(minOldV, v); maxOldV = max(maxOldV, v)
                    }
                    let frameOldW = max(0.0001, hypot(frame[1].x - frame[0].x, (frame[1].y - frame[0].y) * aspect))
                    let frameOldH = max(0.0001, hypot(frame[3].x - frame[0].x, (frame[3].y - frame[0].y) * aspect))
                    let oldSpanU = max(0, maxOldU - minOldU)
                    let oldSpanV = max(0, maxOldV - minOldV)
                    let newSpanU = oldSpanU * actualScale
                    let newSpanV = oldSpanV * actualScale
                    let slackOldU = max(0, frameOldW - oldSpanU)
                    let slackOldV = max(0, frameOldH - oldSpanV)
                    let freeFracU = slackOldU > 1e-5 ? max(0, min(1, minOldU / slackOldU)) : 0.5
                    let freeFracV = slackOldV > 1e-5 ? max(0, min(1, minOldV / slackOldV)) : 0.5
                    let newFrameW = hiU - loU
                    let newFrameH = hiV - loV
                    let newSlackU = newFrameW - newSpanU
                    let newSlackV = newFrameH - newSpanV
                    let newVisU = newSlackU >= 0
                        ? (loU + newSpanU * 0.5 + freeFracU * newSlackU)
                        : (loU + newFrameW * (frameOldW > 1e-5 ? ((minOldU + maxOldU) * 0.5 / frameOldW) : 0.5))
                    let newVisV = newSlackV >= 0
                        ? (loV + newSpanV * 0.5 + freeFracV * newSlackV)
                        : (loV + newFrameH * (frameOldH > 1e-5 ? ((minOldV + maxOldV) * 0.5 / frameOldH) : 0.5))
                    let newVisCenter = CGPoint(
                        x: origin.x + unitU.x * newVisU + unitV.x * newVisV,
                        y: (origin.y + unitU.y * newVisU + unitV.y * newVisV) / aspect)
                    let oldVisCenter = CGPoint(x: visRect.midX, y: visRect.midY)
                    newCenterNorm = CGPoint(
                        x: newVisCenter.x + (oldCenterNorm.x - oldVisCenter.x) * actualScale,
                        y: newVisCenter.y + (oldCenterNorm.y - oldVisCenter.y) * actualScale)
                } else {
                    newCenterNorm = apply(oldCenterNorm)
                }
                var updated = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: newCenterNorm, widthRef: newW, heightRef: newH,
                    angle: refBox.angle, on: original)
                updated.textData = data
                return updated
            }
            if rotate && (!selectionResize || transformHandle == nil) {
                // Rigid rotation + translation preserves ALL 6 geometric shapes
                // including rotated ellipses (`shape.rotation += angle`).
                // V87 (#4): Pivot barrel-roll around Apple Pencil point, Resize knob around center.
                let tx = transformRotation ? 0 : delta.x
                let ty = transformRotation ? 0 : delta.y
                let moved = SelectionGeometry.translated(original, dx: tx, dy: ty)
                let rotationPivot = barrelRotationActive ? transformStart : center
                let pivot = CGPoint(x: rotationPivot.x + tx, y: rotationPivot.y + ty)
                return SelectionGeometry.rotated(moved, around: pivot, angle: angle)
            }
            // V85 (#5): Always preserve geometric shape parameters during Resize
            // scaling/stretching; SelectionGeometry.transformed analytically
            // solves affine circle/ellipse/rectangle transforms without exploding!
            let keepShape = original.shape != nil
            var transformed = SelectionGeometry.transformed(original, by: apply,
                keepShape: keepShape)
            if selectionResize, let handle = transformHandle, handle < 4, !rotate,
               !original.isNote, !original.isImage {
                transformed.appearance.widthMM = original.appearance.widthMM *
                    Double(max(0.04, abs(scaleX)))
            }
            return transformed
        }
        // Only selected strokes and the children of selected notes can change.
        // Avoid mapping and replacing the whole page on every touch sample.
        // During GPU snapshot or single-stroke direct-handle previews, suppress
        // full PencilKit sync on every touch frame and commit once on lift.
        let useFastPreview = pencilKitProjection.superview != nil &&
            (lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform)
        let previousSuppress = suppressPencilKitModelSync
        if useFastPreview { suppressPencilKitModelSync = true }
        for index in transformPreviewIndices where
            transformBefore.indices.contains(index) && page.strokes.indices.contains(index) {
            page.strokes[index] = updatedStroke(transformBefore[index])
        }
        suppressPencilKitModelSync = previousSuppress
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        // V85 (#16): Allow attach & detach transfer highlights in ALL selection
        // modes, including Edit Points when dragging a shape/point out of a Sticky Note!
        if !transformRotation &&
           !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(StickyNoteGeometry.canAttach) {
            let owners = Set(selectedStrokes.compactMap(\.noteParent))
            let source = owners.count == 1 ? owners.first : nil
            let target = noteIndices.reversed().first(where: { index in
                page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                    !page.strokes[index].noteCollapsed &&
                    StickyNoteGeometry.contains(point, note: page.strokes[index])
            }).map { page.strokes[$0].id }
            if target != source { dropTargetNoteID = target; dragSourceNoteID = source }
        }
        if lassoTransformSnapshotActive, pageSize.width > 0, pageSize.height > 0 {
            let W = pageSize.width, H = pageSize.height
            let q0 = apply(CGPoint(x: 0, y: 0))
            let q1 = apply(CGPoint(x: 1, y: 0))
            let q2 = apply(CGPoint(x: 0, y: 1))
            let paperTransform = CGAffineTransform(
                a: q1.x - q0.x,
                b: (q1.y - q0.y) * H / W,
                c: (q2.x - q0.x) * W / H,
                d: q2.y - q0.y,
                tx: q0.x * W,
                ty: q0.y * H)
            let cx = lassoTransformSnapshotPaperRect.midX
            let cy = lassoTransformSnapshotPaperRect.midY
            let viewTransform = CGAffineTransform(translationX: cx, y: cy)
                .concatenating(paperTransform)
                .concatenating(CGAffineTransform(translationX: -cx, y: -cy))
            let clippingToNote = dropTargetNoteID != nil || dragSourceNoteID != nil
            lassoTransformPreviewView.isHidden = clippingToNote
            lassoTransformPreviewView.transform = viewTransform
            if clippingToNote {
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            } else {
                syncActiveLiveOverlayLayers()
            }
        } else if lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform {
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        } else if pencilKitProjection.superview != nil {
            pencilKitProjection.refreshCrispObjects()
        }
        selectionPath = transformPathSnapshot.map(apply)
        if selectedIDs.count == 1,
           let id = selectedIDs.first, let stroke = indexedStroke(withID: id), stroke.isText,
           textSelectionMode == .textBoxEdit {
            selectionPath = TextBoxGeometry.corners(of: stroke)
        } else if directHandle, let id = selectionDirectShape, let stroke = indexedStroke(withID: id) {
            selectionPath = stroke.shape?.points() ?? stroke.samples.map(\.point)
        }
        let frameBounds = CGRect(origin: pageFrame.origin, size: pageFrame.size)
        if let currentBounds = SelectionGeometry.bounds(of: selectedStrokes) {
            let expanded = CGRect(x: frameBounds.minX + currentBounds.minX * frameBounds.width,
                                  y: frameBounds.minY + currentBounds.minY * frameBounds.height,
                                  width: currentBounds.width * frameBounds.width,
                                  height: currentBounds.height * frameBounds.height)
                .insetBy(dx: -24, dy: -24)
            transformDirtyRect = transformDirtyRect.isNull ? expanded :
                transformDirtyRect.union(expanded)
        }
        invalidateInk(transformDirtyRect)
        updateSelectionOverlay()
    }

    // A V31 merge originally bundled five optional bindings, an index check,
    // two reversals and a mutation into one `else if` expression. Keep each
    // lookup typed so Playgrounds can type-check this path independently.
    private func joinFragmentsIfPossible(_ target: (id: UUID, endpoint: Int)) {
        guard let id = selectionDirectShape, let handle = transformHandle else { return }
        guard clippedHandleIndices.indices.contains(handle) else { return }
        guard let index = indexOfStroke(withID: id) else { return }
        guard let other = indexedStroke(withID: target.id) else { return }
        let vertex: Int = clippedHandleIndices[handle]
        let source: InkStroke = page.strokes[index]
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
        let tappedTextBoxEditID: UUID? = (!cancelled && textSelectionMode == .textBoxEdit &&
            transformHandle == nil && !transformRotation && !barrelRotationActive &&
            !transformHadSignificantMotion && selectedIDs.count == 1) ? selectedIDs.first : nil
        let tappedTextBoxScreenPoint = transformLastScreenPoint
        // V97 (#15): Detect a clean tap (without drag) on an existing Dynamic Curve point
        // or Dynamic Elbow bend grip so we can prompt "Möchtest du diesen Punkt entfernen?".
        var tappedDynamicDelete: (strokeID: UUID, handleIndex: Int, screenPoint: CGPoint)? = nil
        if !cancelled, !transformHadSignificantMotion, !dynamicPointInsertedInGesture,
           let directID = selectionDirectShape, let handle = transformHandle,
           let stroke = indexedStroke(withID: directID), let shape = stroke.shape {
            if shape.kind == .dynamicCurve && shape.vertices.count >= 3 && shape.vertices.indices.contains(handle) {
                tappedDynamicDelete = (directID, handle, selectionOverlay.screen(shape.vertices[handle]))
            } else if shape.kind == .dynamicElbow {
                let grips = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices)
                if grips.indices.contains(handle), grips[handle].segmentIndex != nil,
                   shape.vertices.count >= 4 {
                    tappedDynamicDelete = (directID, handle, selectionOverlay.screen(grips[handle].point))
                }
            }
        }
        let before = dynamicPreInsertBefore ?? transformBefore
        dynamicPreInsertBefore = nil
        dynamicPointInsertedInGesture = false
        let usedFastPreview = pencilKitProjection.superview != nil &&
            (lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform)
        let hadGPUTransformSnapshot = lassoTransformSnapshotActive
        let hadLiveSelectionTransform = lassoLiveSelectionTransform
        let startRefRect = lassoTransformStartRefRect
        let finalPreviewStrokes = selectedStrokes
        let finalPreviewIDs = transformPreviewIDs
        let previousSuppress = suppressPencilKitModelSync
        if usedFastPreview { suppressPencilKitModelSync = true }
        if cancelled || tappedTextBoxEditID != nil || tappedDynamicDelete != nil {
            page.strokes = before
            selectionPath = transformPathSnapshot
        }
        else if let target = mergingFragment { joinFragmentsIfPossible(target) }
        else if closingFragment, let id = selectionDirectShape,
                let handle = transformHandle, clippedHandleIndices.indices.contains(handle),
                let index = indexOfStroke(withID: id) {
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
        // V98 (#10): In Edit Points mode on a Dynamic Elbow Curve, auto-collapse any interior
        // grips/corners that were snapped onto a shared height/column on release (always keeping
        // Start and End endpoints intact).
        if !cancelled, tappedDynamicDelete == nil,
           let directID = selectionDirectShape,
           let idx = indexOfStroke(withID: directID),
           var shape = page.strokes[idx].shape,
           shape.kind == .dynamicElbow {
            let collapsed = DynamicCurveGeometry.collapseRedundantElbowCorners(shape.vertices)
            if collapsed != shape.vertices {
                shape.vertices = collapsed
                shape.start = collapsed.first ?? shape.start
                shape.end = collapsed.last ?? shape.end
                page.strokes[idx].setShape(shape)
            }
        }
        if !cancelled && !transformRotation &&
           !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(StickyNoteGeometry.canAttach),
           (dropTargetNoteID != nil || dragSourceNoteID != nil) {
            if let targetID = dropTargetNoteID {
                var attached: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for stroke in page.strokes {
                    if selectedIDs.contains(stroke.id) {
                        var copy = stroke
                        copy.noteParent = targetID
                        attached.append(copy)
                    } else {
                        remaining.append(stroke)
                    }
                }
                if let noteIdx = remaining.firstIndex(where: { $0.id == targetID }) {
                    var insertAt = noteIdx + 1
                    while insertAt < remaining.count && remaining[insertAt].noteParent == targetID {
                        insertAt += 1
                    }
                    remaining.insert(contentsOf: attached, at: insertAt)
                } else {
                    remaining.append(contentsOf: attached)
                }
                page.strokes = remaining
            } else if let source = dragSourceNoteID,
                      let note = indexedStroke(withID: source), !note.noteCollapsed {
                // V84: Detached contents land directly on the source note's Z-layer + 1.
                var detached: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for stroke in page.strokes {
                    if selectedIDs.contains(stroke.id) {
                        var copy = stroke
                        copy.noteParent = nil
                        detached.append(copy)
                    } else {
                        remaining.append(stroke)
                    }
                }
                if let noteIdx = remaining.firstIndex(where: { $0.id == source }) {
                    var insertAt = noteIdx + 1
                    while insertAt < remaining.count && remaining[insertAt].noteParent == source {
                        insertAt += 1
                    }
                    remaining.insert(contentsOf: detached, at: insertAt)
                } else {
                    remaining.append(contentsOf: detached)
                }
                page.strokes = remaining
            }
        }
        // V87 (#6): When shrinking/resizing an unfolded Sticky Note, silently
        // detach any child objects that no longer even touch the note's edge
        // so they seamlessly become normal paper strokes (no visual effect).
        if !cancelled && selectionResize && transformHandle != nil && !transformRotation {
            let resizedNotes = selectedStrokes.filter { $0.isNote && !$0.noteCollapsed }
            for note in resizedNotes {
                let newRect = StickyNoteGeometry.rect(note)
                guard let oldNote = before.first(where: { $0.id == note.id }) else { continue }
                let oldRect = StickyNoteGeometry.rect(oldNote)
                let shrankOrTrimmed = newRect.width < oldRect.width - 1e-4 ||
                    newRect.height < oldRect.height - 1e-4 ||
                    newRect.minX > oldRect.minX + 1e-4 ||
                    newRect.minY > oldRect.minY + 1e-4 ||
                    newRect.maxX < oldRect.maxX - 1e-4 ||
                    newRect.maxY < oldRect.maxY - 1e-4
                guard shrankOrTrimmed else { continue }
                var detached: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for stroke in page.strokes {
                    if stroke.noteParent == note.id &&
                       !StickyNoteGeometry.touchesOrIntersects(stroke, noteRect: newRect) {
                        var copy = stroke
                        copy.noteParent = nil
                        detached.append(copy)
                    } else {
                        remaining.append(stroke)
                    }
                }
                if !detached.isEmpty {
                    if let noteIdx = remaining.firstIndex(where: { $0.id == note.id }) {
                        var insertAt = noteIdx + 1
                        while insertAt < remaining.count && remaining[insertAt].noteParent == note.id {
                            insertAt += 1
                        }
                        remaining.insert(contentsOf: detached, at: insertAt)
                    } else {
                        remaining.append(contentsOf: detached)
                    }
                    page.strokes = remaining
                }
            }
        }
        suppressPencilKitModelSync = previousSuppress
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        closingFragment = false
        mergingFragment = nil
        transformTouch = nil
        transformBefore.removeAll()
        transformBackdropLayers = [nil, nil, nil, nil]
        transformBackdropRect = .null
        transformBackdropReady = false
        transformDirtyRect = .null
        transformPreviewIndices.removeAll(keepingCapacity: true)
        transformPreviewIndicesByLayer = [[], [], [], []]
        transformPreviewIDs.removeAll(keepingCapacity: true)
        transformPrimarySource = nil
        transformHandle = nil
        transformRotation = false
        if let id = selectionDirectShape, let stroke = indexedStroke(withID: id),
           stroke.shape == nil && !stroke.wasPrecisionClipped {
            selectionDirectShape = nil
            clippedHandleIndices = []
        }
        UIView.transition(with: selectionOverlay, duration: 0.12,
                          options: [.transitionCrossDissolve, .allowAnimatedContent]) {
            self.selectionOverlay.manipulating = false
            self.selectionOverlay.activeHandle = nil
        }
        if usedFastPreview {
            // Capture final transformed/detached strokes (including children of moved notes!)
            // for dirty-rect calculation AND zero-flicker atomic handoff!
            let finalAllStrokes = page.strokes.filter { finalPreviewIDs.contains($0.id) }
            let endRefRect = cancelled ? startRefRect : referenceDirtyRect(for: finalAllStrokes.isEmpty ? finalPreviewStrokes : finalAllStrokes)
            var dirtyRects: [CGRect] = []
            if !startRefRect.isNull && !startRefRect.isEmpty { dirtyRects.append(startRefRect) }
            if !endRefRect.isNull && !endRefRect.isEmpty { dirtyRects.append(endRefRect) }
            lassoDirectLiveStrokeID = nil
            lassoLiveSelectionTransform = false
            let needsVectorHandoff = tappedTextBoxEditID == nil &&
                (!hadGPUTransformSnapshot || lassoTransformPreviewView.isHidden || hadLiveSelectionTransform)
            if !hadGPUTransformSnapshot || lassoTransformPreviewView.isHidden {
                clearLassoTransformPreview()
            } else {
                // Keep the crisp GPU preview at its final resting transform (or restored
                // `.identity` pose if cancelled!) until the background tile bake swaps
                // the destination tiles in atomically — zero temporary invisibility on
                // Sticky Note double-taps or cancelled touches.
                if cancelled {
                    lassoTransformPreviewView.transform = .identity
                }
                lassoTransformSnapshotActive = false
                lassoTransformAwaitingSwap = true
                lassoTransformSwapFallbackWork?.cancel()
                let fallback = DispatchWorkItem { [weak self] in
                    self?.clearLassoTransformPreview()
                }
                lassoTransformSwapFallbackWork = fallback
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: fallback)
            }
            if !cancelled && tappedTextBoxEditID == nil && tappedDynamicDelete == nil {
                rebuildStrokeIndex()
                commitSelectionMutation(before, rasterAlreadyUpdated: true)
            }
            // V92 Zero-Flicker Sticky Note Detach/Attach & Handle Resize Handoff:
            // keep final transformed strokes visible on the live overlay until
            // `onCommittedTilesSwapped` swaps the freshly baked Layer 1 tiles in atomically!
            if needsVectorHandoff && !finalAllStrokes.isEmpty {
                let targetRev = pencilKitModelRevision
                for stroke in finalAllStrokes {
                    pendingHandoffStrokes.append((stroke: stroke, layer: 3, revision: targetRev))
                }
                if let lastID = finalAllStrokes.last?.id {
                    scheduleLegacyLiveInkHandoff(for: lastID, after: 0.45)
                }
            }
            syncProjectionHiddenStrokeIDs(dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                          allowsHighResolutionRefresh: false)
            pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                force: true,
                dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                preserveUnaffectedTiles: !dirtyRects.isEmpty,
                allowsHighResolutionRefresh: true)
            pencilKitProjectionRevision = pencilKitModelRevision
            syncActiveLiveOverlayLayers()
            if !desiredLiveOverlayLayers().isEmpty {
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            }
            invalidateInk(bounds)
            if let tapEditID = tappedTextBoxEditID {
                clearLassoTransformPreview()
                beginEditingTextStroke(withID: tapEditID, newlyCreated: false,
                                       tapScreenPoint: tappedTextBoxScreenPoint)
                return
            }
            updateSelectionOverlay()
            if let deleteTarget = tappedDynamicDelete {
                promptDeleteDynamicPoint(strokeID: deleteTarget.strokeID,
                                         handleIndex: deleteTarget.handleIndex,
                                         sourcePoint: deleteTarget.screenPoint)
            }
            return
        }
        if !cancelled && tappedTextBoxEditID == nil && tappedDynamicDelete == nil {
            commitSelectionMutation(before)
        }
        // Cancellation restores the pre-gesture page; retained pixels were
        // never changed during the live selection overlay.
        invalidateInk(bounds)
        if let tapEditID = tappedTextBoxEditID {
            beginEditingTextStroke(withID: tapEditID, newlyCreated: false,
                                   tapScreenPoint: tappedTextBoxScreenPoint)
            return
        }
        updateSelectionOverlay()
        if let deleteTarget = tappedDynamicDelete {
            promptDeleteDynamicPoint(strokeID: deleteTarget.strokeID,
                                     handleIndex: deleteTarget.handleIndex,
                                     sourcePoint: deleteTarget.screenPoint)
        }
    }

    private func commitSelectionMutation(_ before: [InkStroke],
                                         rasterAlreadyUpdated: Bool = false) {
        guard before != page.strokes else { return }
        if !rasterAlreadyUpdated {
            rebuildStrokeIndex()
            if !syncPencilKitDiff(from: before, to: page.strokes) {
                let dirty = changedRegion(before: before, after: page.strokes)
                if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                    rebuildInkLayers()
                }
            }
        }
        undoStack.append(HistoryEntry(before: before, after: page.strokes))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateHistoryButtons()
        invalidateInk(bounds)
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
        let isPopoverSelectionAction = action == .recolor || action == .strokeSettings || action == .menu ||
            action == .lineStartArrow || action == .lineEndArrow ||
            action == .textFontSize || action == .textFontFamily || action == .textBoxStyle ||
            action == .textAlignment || action == .textLineSpacing || action == .textFormat
        if !isPopoverSelectionAction {
            if penSelectionOnly && penPanel != nil { closePenPanel(animated: true) }
            if openPopover != nil { closePopover(animated: true) }
            closeArrowheadBar(animated: true)
        } else if action != .lineStartArrow && action != .lineEndArrow {
            closeArrowheadBar(animated: true)
        }
        switch action {
        case .textFontSize, .textFontFamily, .textBoxStyle,
             .textAlignment, .textLineSpacing, .textFormat:
            handleSelectionTextAction(action)
            return
        case .fold, .unfold:
            let notes = selectedStrokes.filter(\.isNote)
            guard notes.count == 1, let note = notes.first,
                  (action == .fold && !note.noteCollapsed ||
                   action == .unfold && note.noteCollapsed && !selectionResize) else { return }
            toggleNote(note.id)
        case .pointsMode:
            // A group is reduced to exactly the foremost editable shape.
            guard let stroke = page.strokes.last(where: {
                selectedIDs.contains($0.id) && editablePointShape($0)
            }) else { return }
            selectSingleStroke(stroke.id)
        case .strokeSettings:
            showSelectionStrokeSettings()
        case .recolor:
            if let button = selectionBar.buttons.first(where: { $0.0 == .recolor })?.1 {
                if penPanel is PenPaletteViewController ||
                   penPanel is StickyNoteColorPanel {
                    closePenPanel(animated: true)
                    return
                }
                if penPanel != nil { closePenPanel(animated: false) }
                if selectedStrokes.allSatisfy(\.isNote) {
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
                        self.closePenPanel(animated: true)
                    }
                    showPenPanel(panel, from: button, forSelection: true)
                    return
                }
                if selectedStrokes.allSatisfy(\.isText) {
                    let currentHex = (editingTextStrokeID != nil)
                        ? activeTextFormatting.colorHex
                        : (selectedStrokes.first?.textData?.formatting.colorHex ?? activeTextFormatting.colorHex)
                    let pal = PenPaletteViewController(
                        family: .main, store: penSettings,
                        addingFromDock: false,
                        initialColorHex: currentHex)
                    pal.customTitle = "Farbe"
                    pal.hideSettingsButton = true
                    pal.singleResetTitle = "Farbe zurücksetzen"
                    pal.isSingleResetEnabled = { [weak self] in
                        guard let self else { return false }
                        let hex = (self.editingTextStrokeID != nil)
                            ? self.activeTextFormatting.colorHex
                            : (self.selectedStrokes.first?.textData?.formatting.colorHex ?? self.activeTextFormatting.colorHex)
                        return hex != TextToolPreferences.shared.defaultFormatting.colorHex
                    }
                    pal.onSingleReset = { [weak self] in
                        let def = TextToolPreferences.shared.defaultFormatting.colorHex
                        self?.applyTextColorChange(def)
                    }
                    pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
                    pal.onSelectionColor = { [weak self] hex in
                        self?.applyTextColorChange(hex)
                    }
                    showPenPanel(pal, from: button, forSelection: true)
                    return
                }
                showPenPalette(for: selectedStrokes.last.map { stroke in
                    PenFamily.allCases.first(where: { $0.drawingTool == stroke.tool }) ?? .main
                } ?? .main, adding: false, from: button, forSelection: true)
            }
        case .lineStartArrow, .lineEndArrow:
            let button = selectionBar.buttons.first { $0.0 == action }?.1 ?? selectionBar
            if arrowheadBarPopover != nil && arrowheadBarAction == action {
                closeArrowheadBar(animated: true)
                return
            }
            if penPanel != nil { closePenPanel(animated: false) }
            if openPopover != nil { closePopover(animated: false) }
            openArrowheadBar(for: action, from: button)
        case .menu:
            if penPanel is SelectionListViewController {
                closePenPanel(animated: true)
                return
            }
            if penPanel != nil { closePenPanel(animated: false) }
            if openPopover != nil { closePopover(animated: false) }
            closeArrowheadBar(animated: false)
            let canResize = selectionBar.allowsResize && !selectionResize
            let canPoints = selectionBar.allowsPointsMode
            let canStrokeSettings = selectionBar.allowsStrokeSettings
            let canArrowheads = selectionBar.allowsArrowheadActions
            let canRecolor = selectionBar.allowsRecolor
            let canCropImage = selectionBar.allowsCropImage
            let canTextActions = selectionBar.allowsTextActions
            let canFold = selectionBar.noteAction == .fold
            let canUnfold = selectionBar.noteAction == .unfold
            let hasSelection = !selectedIDs.isEmpty
            let hasSelectedImages = selectedStrokes.contains(where: \.isImage)
            let canRecolorEnabled = hasSelection && canRecolor
            let canPaste = !clipboard.isEmpty
            // V98 (#13): "Objekt erstellen" is ALWAYS shown in the Lasso `…` menu, enabled only
            // in Normal Lasso or Resize selection mode with at least one compatible element.
            let canCreateObject = hasSelection &&
                selectionDirectShape == nil &&
                textSelectionMode == .none &&
                !ObjectsLibraryStore.compatibleObjectStrokes(from: selectedStrokes).isEmpty
            // V97 (#18) / V98 (#13): Always list ALL actions offered in the Selection Bar & menu,
            // graying out currently inapplicable options cleanly.
            typealias MenuEntry = SelectionListViewController.Entry
            var entries: [MenuEntry] = []
            entries.reserveCapacity(26)
            entries.append(MenuEntry(action: .createObject, title: "Objekt erstellen", icon: "G11CreateObjectGreen", enabled: canCreateObject))
            entries.append(MenuEntry(action: .textFontFamily, title: "Schriftart", icon: "textformat", enabled: canTextActions))
            entries.append(MenuEntry(action: .textFontSize, title: "Schriftgröße", icon: "textformat.size", enabled: canTextActions))
            entries.append(MenuEntry(action: .textFormat, title: "Formatierung", icon: "bold.italic.underline", enabled: canTextActions))
            entries.append(MenuEntry(action: .textAlignment, title: "Ausrichtung", icon: "text.alignleft", enabled: canTextActions))
            entries.append(MenuEntry(action: .textLineSpacing, title: "Zeilenabstand", icon: "arrow.up.and.down.text.horizontal", enabled: canTextActions))
            entries.append(MenuEntry(action: .textBoxStyle, title: "Textfeld-Stil", icon: "B05TextBoxStyleGreen", enabled: canTextActions))
            entries.append(MenuEntry(action: .lineStartArrow, title: "Linienanfang", icon: "B10LineStartGreen", enabled: canArrowheads))
            entries.append(MenuEntry(action: .lineEndArrow, title: "Linienende", icon: "B10LineEndGreen", enabled: canArrowheads))
            entries.append(MenuEntry(action: .fold, title: "Einklappen", icon: "NoteFold", enabled: canFold))
            entries.append(MenuEntry(action: .unfold, title: "Ausklappen", icon: "NoteUnfold", enabled: canUnfold))
            entries.append(MenuEntry(action: .cropImage, title: "Bild zuschneiden", icon: "B06CropImage", enabled: canCropImage))
            entries.append(MenuEntry(action: .lockImages, title: "Sperren", icon: "B01LockGreen", enabled: hasSelectedImages))
            entries.append(MenuEntry(action: .resize, title: "Größe anpassen", icon: "arrow.up.left.and.arrow.down.right", enabled: canResize))
            entries.append(MenuEntry(action: .pointsMode, title: "Punkte verschieben", icon: "circle.dotted", enabled: canPoints))
            entries.append(MenuEntry(action: .recolor, title: "Farbe ändern", icon: "paintpalette", enabled: canRecolorEnabled))
            entries.append(MenuEntry(action: .strokeSettings, title: "Stiftdicke anpassen", icon: "lineweight", enabled: canStrokeSettings))
            entries.append(MenuEntry(action: .cut, title: "Ausschneiden", icon: "scissors", enabled: hasSelection))
            entries.append(MenuEntry(action: .copy, title: "Kopieren", icon: "doc.on.doc", enabled: hasSelection))
            let canDuplicate = hasSelection && selectionBar.allowsDuplicate
            entries.append(MenuEntry(action: .duplicate, title: "Duplizieren", icon: "square.on.square", enabled: canDuplicate))
            entries.append(MenuEntry(action: .paste, title: "Einsetzen", icon: "doc.on.clipboard", enabled: canPaste))
            entries.append(MenuEntry(action: .front, title: "Nach vorne", icon: "square.3.layers.3d.top.filled", enabled: hasSelection))
            entries.append(MenuEntry(action: .back, title: "Nach hinten", icon: "square.3.layers.3d.bottom.filled", enabled: hasSelection))
            entries.append(MenuEntry(action: .screenshot, title: "Bildschirmfoto", icon: "camera.viewfinder", enabled: hasSelection))
            entries.append(MenuEntry(action: .delete, title: "Löschen", icon: "trash", enabled: hasSelection, destructive: true))
            let panel = SelectionListViewController(entries: entries)
            panel.onActivation = { [weak self] button, pencil in
                self?.selectionActionFeedback(button, pencil: pencil)
            }
            panel.onChoice = { [weak self] choice in
                guard let self else { return }
                self.closePenPanel(animated: false)
                if choice == .paste {
                    let center = SelectionGeometry.bounds(of: self.selectedStrokes)
                    self.pastePoint = CGPoint(x: (center?.midX ?? 0.5) + 18 / max(1, self.pageFrame.width),
                                              y: (center?.midY ?? 0.5) + 18 / max(1, self.pageFrame.height))
                }
                self.performSelectionAction(choice, feedback: false)
            }
            let menuButton = selectionBar.buttons.first { $0.0 == .menu }?.1
            showPenPanel(panel, from: menuButton ?? selectionBar, forSelection: true)
        case .screenshot:
            showSelectionScreenshot()
        case .createObject:
            presentCreateObjectOverlay()
        case .copy, .cut:
            var copied: [InkStroke] = []
            if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
                // V100 (#12): Copying/cutting a table includes its cell contents cleanly!
                copied.append(tableStroke)
                for s in page.strokes where TableGeometry.isTableCompatible(s, excludingTableID: tableStroke.id) {
                    if TableGeometry.ownedCell(of: s, in: td) != nil {
                        copied.append(s)
                    }
                }
            } else {
                copied = selectedStrokes + page.strokes.filter { ink in
                    ink.noteParent.map { selectedIDs.contains($0) } ?? false
                }
            }
            clipboard = copied
            clipboardCenter = SelectionGeometry.bounds(of: clipboard).map {
                CGPoint(x: $0.midX, y: $0.midY)
            } ?? .zero
            if action == .cut {
                let cutIDs = Set(copied.map(\.id))
                page.strokes.removeAll { cutIDs.contains($0.id) ||
                    ($0.noteParent.map { cutIDs.contains($0) } ?? false) }
                clearSelection()
                commitSelectionMutation(before)
            } else { showCopiedNotice() }
        case .duplicate, .paste:
            if action == .duplicate && !selectionBar.allowsDuplicate { return }
            let originals = action == .paste ? clipboard :
                selectedStrokes + page.strokes.filter { ink in
                    ink.noteParent.map { selectedIDs.contains($0) } ?? false
                }
            guard !originals.isEmpty else { return }
            // V100 (#12): Smart non-colliding Table Paste with nearest-free-spot search!
            if action == .paste,
               let copiedTable = originals.first(where: \.isTable),
               let td = copiedTable.tableData {
                let tBounds = td.bounds
                guard let freeOrigin = TableGeometry.findFreePasteOrigin(
                    tableSize: tBounds.size,
                    preferredCenter: pastePoint,
                    existingStrokes: page.strokes) else {
                    showTableBannerMessage("Kein freier Platz für die kopierte Tabelle!")
                    return
                }
                let dx = freeOrigin.x - tBounds.minX
                let dy = freeOrigin.y - tBounds.minY
                var pastedTableID = UUID()
                var copies: [InkStroke] = []
                for stroke in originals {
                    var copy = SelectionGeometry.translated(stroke, dx: dx, dy: dy)
                    copy.id = UUID()
                    if stroke.isTable { pastedTableID = copy.id }
                    copies.append(copy)
                }
                page.strokes += copies
                rebuildStrokeIndex()
                if tool != .lasso || preparedTool != nil { select(.lasso) }
                selectTable(pastedTableID)
                commitSelectionMutation(before)
                pencilKitProjection.invalidateDecorations()
                return
            }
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
                if let parent = stroke.noteParent {
                    copy.noteParent = noteIDs[parent] ?? (action == .paste ? nil : parent)
                }
                copies.append(copy)
            }
            // Select only objects that were explicitly selected before the
            // duplicate. Children copied with their note remain grouped, while
            // independently selected inner strokes remain movable afterward.
            let copiedSelection = Set(zip(originals, copies).compactMap { source, copy in
                selectedIDs.contains(source.id) ||
                    (action == .paste && copy.noteParent == nil)
                    ? copy.id : nil
            })
            page.strokes += copies
            rebuildStrokeIndex()
            if action == .paste && (tool != .lasso || preparedTool != nil) {
                select(.lasso)
            }
            selectedIDs = copiedSelection
            // Build the controls from COPIES; never leave the stale old
            // contour between the copy commit and the new resize handles.
            selectionPath.removeAll()
            selectionDirectShape = nil
            clippedHandleIndices = []
            selectionResize = false
            if selectedIDs.isEmpty { clearSelection() }
            else { performSelectionAction(.resize, feedback: false) }
            commitSelectionMutation(before)
        case .delete:
            page.strokes.removeAll { selectedIDs.contains($0.id) ||
                ($0.noteParent.map { selectedIDs.contains($0) } ?? false) }
            clearSelection()
            commitSelectionMutation(before)
        case .front:
            // V99 (#10): Tables live in their own isolated layer group (above Highlighter, below everything else).
            if !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable) {
                var movedTables: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for s in page.strokes {
                    if selectedIDs.contains(s.id) { movedTables.append(s) }
                    else { remaining.append(s) }
                }
                remaining.append(contentsOf: movedTables)
                page.strokes = remaining
                commitSelectionMutation(before)
                pencilKitProjection.invalidateDecorations()
                return
            }
            // V92 Unified Single Layer Group: move selected items (and any children of
            // selected Sticky Notes, kept grouped right after their parent!) to the front
            // of `page.strokes` (or front of parent Sticky Note's child block if note-scoped).
            let selectedNoteIDs = Set(selectedStrokes.filter(\.isNote).map(\.id))
            let unitIDs: Set<UUID> = Set(page.strokes.compactMap { s in
                if selectedIDs.contains(s.id) { return s.id }
                if let p = s.noteParent, selectedNoteIDs.contains(p) { return s.id }
                return nil
            })
            let owners = Set(selectedStrokes.compactMap(\.noteParent))
            let sameNoteOnly = selectedNoteIDs.isEmpty && owners.count == 1 &&
                selectedStrokes.allSatisfy { $0.noteParent == owners.first }
            var moved: [InkStroke] = []
            var remaining: [InkStroke] = []
            remaining.reserveCapacity(page.strokes.count)
            for s in page.strokes {
                if unitIDs.contains(s.id) { moved.append(s) } else { remaining.append(s) }
            }
            if sameNoteOnly, let parentID = owners.first,
               let noteIdx = remaining.firstIndex(where: { $0.id == parentID }) {
                var insertAt = noteIdx + 1
                while insertAt < remaining.count && remaining[insertAt].noteParent == parentID {
                    insertAt += 1
                }
                remaining.insert(contentsOf: moved, at: insertAt)
            } else {
                // Keep Sticky Note children directly adjacent to their parent note.
                var orderedMoved: [InkStroke] = []
                var emitted = Set<UUID>()
                for s in moved where !emitted.contains(s.id) {
                    if let p = s.noteParent, selectedNoteIDs.contains(p) { continue }
                    orderedMoved.append(s)
                    emitted.insert(s.id)
                    if s.isNote {
                        for child in moved where child.noteParent == s.id && !emitted.contains(child.id) {
                            orderedMoved.append(child)
                            emitted.insert(child.id)
                        }
                    }
                }
                for s in moved where !emitted.contains(s.id) { orderedMoved.append(s) }
                remaining.append(contentsOf: orderedMoved)
            }
            page.strokes = remaining
            enforceLockedImagesAtBack()
            commitSelectionMutation(before)
        case .back:
            // V99 (#10): Tables reorder only among other tables inside their dedicated layer group.
            if !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable) {
                var movedTables: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for s in page.strokes {
                    if selectedIDs.contains(s.id) { movedTables.append(s) }
                    else { remaining.append(s) }
                }
                page.strokes = movedTables + remaining
                enforceLockedImagesAtBack()
                commitSelectionMutation(before)
                pencilKitProjection.invalidateDecorations()
                return
            }
            let selectedNoteIDs = Set(selectedStrokes.filter(\.isNote).map(\.id))
            let unitIDs: Set<UUID> = Set(page.strokes.compactMap { s in
                if selectedIDs.contains(s.id) { return s.id }
                if let p = s.noteParent, selectedNoteIDs.contains(p) { return s.id }
                return nil
            })
            let owners = Set(selectedStrokes.compactMap(\.noteParent))
            let sameNoteOnly = selectedNoteIDs.isEmpty && owners.count == 1 &&
                selectedStrokes.allSatisfy { $0.noteParent == owners.first }
            var moved: [InkStroke] = []
            var remaining: [InkStroke] = []
            remaining.reserveCapacity(page.strokes.count)
            for s in page.strokes {
                if unitIDs.contains(s.id) { moved.append(s) } else { remaining.append(s) }
            }
            if sameNoteOnly, let parentID = owners.first,
               let noteIdx = remaining.firstIndex(where: { $0.id == parentID }) {
                remaining.insert(contentsOf: moved, at: noteIdx + 1)
            } else {
                var orderedMoved: [InkStroke] = []
                var emitted = Set<UUID>()
                for s in moved where !emitted.contains(s.id) {
                    if let p = s.noteParent, selectedNoteIDs.contains(p) { continue }
                    orderedMoved.append(s)
                    emitted.insert(s.id)
                    if s.isNote {
                        for child in moved where child.noteParent == s.id && !emitted.contains(child.id) {
                            orderedMoved.append(child)
                            emitted.insert(child.id)
                        }
                    }
                }
                for s in moved where !emitted.contains(s.id) { orderedMoved.append(s) }
                let lockedPrefix = remaining.prefix(while: \.isLocked).count
                remaining.insert(contentsOf: orderedMoved, at: lockedPrefix)
            }
            page.strokes = remaining
            enforceLockedImagesAtBack()
            commitSelectionMutation(before)
        case .lockImages:
            // V87 (#18): Permanently lock all selected images to the very back
            // background layer and clear the selection.
            let targetImageIDs = Set(selectedStrokes.filter(\.isImage).map(\.id))
            guard !targetImageIDs.isEmpty else { return }
            for i in page.strokes.indices where targetImageIDs.contains(page.strokes[i].id) {
                page.strokes[i].isLocked = true
                page.strokes[i].noteParent = nil
            }
            enforceLockedImagesAtBack()
            clearSelection()
            commitSelectionMutation(before)
            if showingImageSettings { refreshLockedImagesSettingsList() }
        case .cropImage:
            // V100 (#4): Allow cropping whenever exactly 1 image is selected, even with other items.
            let images = selectedStrokes.filter(\.isImage)
            guard images.count == 1, let target = images.first else { return }
            openImageCropWindow(for: target)
        case .resize:
            if editingTextStrokeID != nil {
                let editID = editingTextStrokeID
                commitActiveTextEditing(returnIfUnpinned: false)
                if let editID, indexedStroke(withID: editID) != nil {
                    enterTextBoxEdit(for: editID)
                    return
                }
            }
            selectedIDs.subtract(page.strokes.filter { $0.isNote && $0.noteCollapsed }.map(\.id))
            if selectedIDs.isEmpty { clearSelection(); return }
            // V91 (#29): Selecting a SINGLE Text Box and tapping Resize directly enters
            // Text Box Edit Mode (width handles [6, 7] + top rotation + 6 text options).
            if selectedStrokes.count == 1, selectedStrokes[0].isText {
                enterTextBoxEdit(for: selectedStrokes[0].id)
                return
            }
            // V99 (#10): Selecting a single Table enters custom cell-edge-grip Table Resize mode.
            if selectedStrokes.count == 1, selectedStrokes[0].isTable {
                selectTable(selectedStrokes[0].id)
                return
            }
            // General Resize mode for multi/mixed selections (V91 #37: measure
            // style-less text boxes by actual visual text ink extent, not empty container!).
            textSelectionMode = .none
            selectionResize = true
            selectionDirectShape = nil
            clippedHandleIndices = []
            if selectedStrokes.count == 1, selectedStrokes[0].isImage {
                selectionPath = ImageGeometry.corners(of: selectedStrokes[0])
            } else if let box = SelectionGeometry.bounds(of: selectedStrokes, visualTextBounds: true) {
                let tightFrame = selectedStrokes.allSatisfy { $0.isNote || $0.isImage || $0.isText }
                let padX = (tightFrame ? 0 : 8) / max(1, pageFrame.width)
                let padY = (tightFrame ? 0 : 8) / max(1, pageFrame.height)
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
        if penPanel != nil { closePenPanel(animated: false) }
        if openPopover != nil { closePopover(animated: false) }
        if let presented = presenter.presentedViewController {
            presented.dismiss(animated: false) { [weak self] in self?.showSelectionStrokeSettings() }
            return
        }
        let average = eligible.reduce(0) { $0 + $1.appearance.widthMM } /
            Double(eligible.count)
        // V99 (#10): Tables do NOT support dashed or dotted borders.
        let hasPattern = eligible.contains { $0.tool != .pencil && !$0.isTable }
        // V96 (#10): Show "Abrundung" slider ONLY when at least one selected shape is a
        // rectangle or polyline (closed or open) — never for circles, curves, or freehand.
        let roundable = eligible.filter {
            !$0.isNote && !$0.isImage && !$0.isText && !$0.isTable && ($0.shape?.supportsCornerRounding == true)
        }
        let roundableIDs = Set(roundable.map(\.id))
        let initialCornerRounding: Double? = roundable.isEmpty
            ? nil
            : roundable.reduce(0.0) { $0 + Double($1.shape?.cornerRounding ?? 0) } / Double(roundable.count)
        // V99 (#11): Closed geometric shapes support "Kein Strich" / "Strich aktivieren".
        let closedGeometricShapes = eligible.filter(\.isClosedGeometricShape)
        let closedShapeIDs = Set(closedGeometricShapes.map(\.id))
        let canToggleNoOutline = !closedGeometricShapes.isEmpty && closedGeometricShapes.count == eligible.count
        let initialHideOutline = canToggleNoOutline && closedGeometricShapes.allSatisfy(\.appearance.hideOutline)
        let panel = SelectionStrokeSettingsViewController(
            average: average, pattern: eligible[0].appearance.pattern,
            showPatterns: hasPattern,
            initialCornerRounding: initialCornerRounding,
            canToggleNoOutline: canToggleNoOutline,
            initialHideOutline: initialHideOutline)
        let before = page.strokes
        let ids = Set(eligible.map(\.id))
        let hasTables = eligible.contains(where: \.isTable)
        let startRefRect = referenceDirtyRect(for: eligible)
        panel.onEdit = { [weak self] mm, pattern in
            guard let self else { return }
            let quantized = (mm * 20).rounded() / 20
            var changed = false
            for index in self.page.strokes.indices where ids.contains(self.page.strokes[index].id) {
                if abs(self.page.strokes[index].appearance.widthMM - quantized) > 0.0001 {
                    changed = true; break
                }
                if !self.page.strokes[index].isTable &&
                   self.page.strokes[index].tool != .pencil &&
                   self.page.strokes[index].appearance.pattern != pattern {
                    changed = true; break
                }
            }
            guard changed else { return }
            if hasTables {
                for index in self.page.strokes.indices where ids.contains(self.page.strokes[index].id) && self.page.strokes[index].isTable {
                    self.page.strokes[index].appearance.widthMM = max(TableGeometry.minWidthMM, min(TableGeometry.maxWidthMM, quantized))
                    self.page.strokes[index].appearance.pattern = .solid
                }
                self.pencilKitProjection.setCommitted(self.page.strokes, revision: self.pencilKitModelRevision,
                                                      force: true, allowsHighResolutionRefresh: false)
                self.pencilKitProjection.invalidateDecorations()
                if eligible.allSatisfy(\.isTable) {
                    self.updateSelectionOverlay()
                    return
                }
            }
            if self.pencilKitProjection.superview != nil {
                let nonTableIDs = Set(eligible.filter { !$0.isTable }.map(\.id))
                if self.lassoLiveEditedStrokeIDs.isEmpty && !nonTableIDs.isEmpty {
                    self.lassoLiveEditedStrokeIDs = nonTableIDs
                    let hideRects = startRefRect.isNull ? nil : [startRefRect]
                    self.syncProjectionHiddenStrokeIDs(dirtyRects: hideRects,
                                                       allowsHighResolutionRefresh: true)
                }
                let previousSuppress = self.suppressPencilKitModelSync
                self.suppressPencilKitModelSync = true
                for index in self.page.strokes.indices where nonTableIDs.contains(self.page.strokes[index].id) {
                    self.page.strokes[index].appearance.widthMM = quantized
                    if self.page.strokes[index].tool != .pencil {
                        self.page.strokes[index].appearance.pattern = pattern
                    }
                    // V99 (#6): Editing thickness/pattern on ANY Fountain or Brush stroke (freehand or shape)
                    // converts it cleanly into Fineliner ("ballpoint").
                    if self.page.strokes[index].tool == .fineliner &&
                       self.page.strokes[index].appearance.kind != "ballpoint" {
                        self.page.strokes[index].appearance.kind = "ballpoint"
                    }
                }
                self.suppressPencilKitModelSync = previousSuppress
                self.syncActiveLiveOverlayLayers()
                self.updateLiveOverlayTipRectForCurrentState()
                self.pencilKitProjection.invalidateLiveInk()
                self.updateSelectionOverlay()
                return
            }
            let previous = self.page.strokes
            let previousCount = previous.count
            for index in self.page.strokes.indices where ids.contains(self.page.strokes[index].id) {
                self.page.strokes[index].appearance.widthMM = quantized
                if !self.page.strokes[index].isTable && self.page.strokes[index].tool != .pencil {
                    self.page.strokes[index].appearance.pattern = pattern
                }
                if self.page.strokes[index].tool == .fineliner &&
                   self.page.strokes[index].appearance.kind != "ballpoint" {
                    self.page.strokes[index].appearance.kind = "ballpoint"
                }
            }
            self.rebuildStrokeIndex()
            let dirty = self.changedRegion(before: previous, after: self.page.strokes)
            if dirty.isNull || !self.rebakeInkRegion(dirty, previousStrokeCount: previousCount) {
                self.rebuildInkLayers()
            }
            self.updateSelectionOverlay()
        }
        // V99 (#11): "Kein Strich" / "Strich aktivieren" for closed geometric shapes.
        // Auto-enables 10% fill when turning off outline on an unfilled shape!
        panel.onToggleHideOutline = { [weak self] hide in
            guard let self, !closedShapeIDs.isEmpty else { return }
            for index in self.page.strokes.indices where closedShapeIDs.contains(self.page.strokes[index].id) {
                self.page.strokes[index].appearance.hideOutline = hide
                if hide && self.page.strokes[index].appearance.fillOpacity < 0.001 {
                    self.page.strokes[index].appearance.fillOpacity = 0.1
                }
            }
            if !self.lassoLiveEditedStrokeIDs.isEmpty {
                self.lassoLiveEditedStrokeIDs.removeAll()
                self.syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: true)
            }
            self.pencilKitModelRevision &+= 1
            self.pencilKitProjection.setCommitted(self.page.strokes, revision: self.pencilKitModelRevision,
                                                  force: true, allowsHighResolutionRefresh: true)
            self.pencilKitProjectionRevision = self.pencilKitModelRevision
            self.pencilKitProjection.invalidateDecorations()
            self.syncActiveLiveOverlayLayers()
            self.pencilKitProjection.invalidateLiveInk()
            self.invalidateInk(self.bounds)
            self.updateSelectionOverlay()
        }
        panel.onCornerRoundingEdit = { [weak self] rounding in
            guard let self, !roundableIDs.isEmpty else { return }
            let clamped = CGFloat(min(1, max(0, (rounding * 100).rounded() / 100)))
            var changed = false
            for index in self.page.strokes.indices where roundableIDs.contains(self.page.strokes[index].id) {
                if let sh = self.page.strokes[index].shape, abs(sh.cornerRounding - clamped) > 0.0005 {
                    changed = true; break
                }
            }
            guard changed else { return }
            if self.pencilKitProjection.superview != nil {
                if self.lassoLiveEditedStrokeIDs.isEmpty {
                    self.lassoLiveEditedStrokeIDs = ids
                    let hideRects = startRefRect.isNull ? nil : [startRefRect]
                    self.syncProjectionHiddenStrokeIDs(dirtyRects: hideRects,
                                                       allowsHighResolutionRefresh: true)
                }
                let previousSuppress = self.suppressPencilKitModelSync
                self.suppressPencilKitModelSync = true
                var needsFillRefresh = false
                for index in self.page.strokes.indices where roundableIDs.contains(self.page.strokes[index].id) {
                    if var sh = self.page.strokes[index].shape {
                        sh.cornerRounding = clamped
                        self.page.strokes[index].setShape(sh)
                        if self.page.strokes[index].tool == .fineliner &&
                           self.page.strokes[index].appearance.kind != "ballpoint" {
                            self.page.strokes[index].appearance.kind = "ballpoint"
                        }
                        if self.page.strokes[index].appearance.fillOpacity > 0 {
                            needsFillRefresh = true
                        }
                    }
                }
                self.suppressPencilKitModelSync = previousSuppress
                self.syncActiveLiveOverlayLayers()
                self.updateLiveOverlayTipRectForCurrentState()
                self.pencilKitProjection.invalidateLiveInk()
                if needsFillRefresh { self.pencilKitProjection.invalidateDecorations() }
                self.updateSelectionOverlay()
                return
            }
            let previous = self.page.strokes
            let previousCount = previous.count
            for index in self.page.strokes.indices where roundableIDs.contains(self.page.strokes[index].id) {
                if var sh = self.page.strokes[index].shape {
                    sh.cornerRounding = clamped
                    self.page.strokes[index].setShape(sh)
                    if self.page.strokes[index].tool == .fineliner &&
                       self.page.strokes[index].appearance.kind != "ballpoint" {
                        self.page.strokes[index].appearance.kind = "ballpoint"
                    }
                }
            }
            self.rebuildStrokeIndex()
            let dirty = self.changedRegion(before: previous, after: self.page.strokes)
            if dirty.isNull || !self.rebakeInkRegion(dirty, previousStrokeCount: previousCount) {
                self.rebuildInkLayers()
            }
            self.updateSelectionOverlay()
        }
        panel.onFinish = { [weak self] in
            guard let self else { return }
            let hadLiveOverlay = !self.lassoLiveEditedStrokeIDs.isEmpty
            if hadLiveOverlay {
                let endRefRect = self.referenceDirtyRect(
                    for: self.page.strokes.filter { ids.contains($0.id) })
                var dirtyRects: [CGRect] = []
                if !startRefRect.isNull && !startRefRect.isEmpty { dirtyRects.append(startRefRect) }
                if !endRefRect.isNull && !endRefRect.isEmpty { dirtyRects.append(endRefRect) }
                self.lassoLiveEditedStrokeIDs.removeAll()
                self.syncProjectionHiddenStrokeIDs(
                    dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                    allowsHighResolutionRefresh: false)
                self.rebuildStrokeIndex()
                if !self.syncPencilKitDiff(from: before, to: self.page.strokes) {
                    self.syncPencilKitProjection(forceCommitted: true)
                }
                self.syncActiveLiveOverlayLayers()
                self.pencilKitProjection.invalidateLiveInk()
            }
            self.commitSelectionMutation(before, rasterAlreadyUpdated: true)
        }
        let button = selectionBar.buttons.first { $0.0 == .strokeSettings }?.1
        showPenPanel(panel, from: button ?? selectionBar, forSelection: true)
    }

    private func showSelectionScreenshot() {
        guard !selectedIDs.isEmpty, pageFrame.width > 0 else { return }
        let points: [CGPoint]
        if selectionPath.isEmpty {
            points = selectedStrokes.flatMap { stroke -> [CGPoint] in
                if let td = stroke.tableData {
                    let b = td.bounds
                    return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY)]
                }
                return stroke.samples.map(\.point)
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
            self.drawInk(in: ctx, frame: frame, limitedTo: area,
                         diagnosticStage: .export)
        }
        // V85 (#20) & V99 (#7): Custom in-app overlay inserted BELOW hoverOverlay;
        // dismiss squeeze bar/popovers and lock background scrolling while modal is open.
        dismissBar3Windows()
        hideSqueezeRing()
        closeArrowheadBar(animated: false)
        screenshotOverlay?.removeFromSuperview()
        let overlay = ScreenshotOverlayView(image: image)
        overlay.frame = bounds
        overlay.alpha = 0
        overlay.onClose = { [weak self, weak overlay] in
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self?.screenshotOverlay === overlay {
                    self?.screenshotOverlay = nil
                    self?.updateFingerScrollViewTouchPolicy()
                    self?.updateHoverCursor()
                }
            })
        }
        overlay.onSavedToPhotos = { [weak self] in
            self?.showNotice("✓  In Fotos gesichert")
        }
        overlay.onShareRequested = { [weak self] img, sourceView in
            guard let self, let root = self.window?.rootViewController else { return }
            let activity = UIActivityViewController(activityItems: [img], applicationActivities: nil)
            activity.popoverPresentationController?.sourceView = sourceView
            activity.popoverPresentationController?.sourceRect = sourceView.bounds
            root.present(activity, animated: true)
        }
        insertSubview(overlay, belowSubview: hoverOverlay)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        screenshotOverlay = overlay
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        UIView.animate(withDuration: 0.18) { overlay.alpha = 1 }
    }

    // MARK: - V98 (#13): Create Object Flow & Insert Saved Objects

    /// Computes padded normalized bounds for rendering compatible selected elements onto a
    /// transparent canvas without clipping thick strokes, arrowheads, or shadows.
    private func compatibleVisualRenderBounds(for strokes: [InkStroke]) -> CGRect? {
        guard let raw = SelectionGeometry.bounds(of: strokes, visualTextBounds: true) else {
            return nil
        }
        var maxHalfNorm: CGFloat = 0.006
        for stroke in strokes {
            let mm = CGFloat(max(0.2, stroke.appearance.widthMM))
            // A5 page width is 148 mm; generous padding guarantees zero clipping before tight alpha-trim.
            var half = (mm / 148.0) * 1.65
            if stroke.supportsArrowheads { half += 0.028 }
            if stroke.tool == .tape { half += 0.014 }
            if half > maxHalfNorm { maxHalfNorm = half }
        }
        let padX = maxHalfNorm
        let padY = maxHalfNorm / InkGeometry.pageAspect
        let w = max(0.004, raw.width)
        let h = max(0.004, raw.height)
        return CGRect(x: raw.minX - padX, y: raw.minY - padY,
                      width: w + padX * 2, height: h + padY * 2)
    }

    /// Renders ONLY the compatible strokes onto a transparent high-resolution bitmap and trims
    /// spare transparent borders tightly so both preview and saved image fit edge-to-edge.
    private func renderCompatibleStrokesTransparentImage(_ strokes: [InkStroke],
                                                         paddedBounds: CGRect,
                                                         maxPixelDimension: CGFloat) -> UIImage? {
        let aspect = InkGeometry.pageAspect
        let physW = max(1e-4, paddedBounds.width)
        let physH = max(1e-4, paddedBounds.height * aspect)
        let scaleFactor = maxPixelDimension / max(physW, physH)
        let pixelW = max(16, min(maxPixelDimension, ceil(physW * scaleFactor)))
        let pixelH = max(16, min(maxPixelDimension, ceil(physH * scaleFactor)))

        // Virtual A5 page frame scaled so `paddedBounds` maps 1:1 onto `[0..pixelW, 0..pixelH]`.
        let virtualPageW = pixelW / physW
        let virtualPageH = virtualPageW * aspect
        let virtualPageFrame = CGRect(
            x: -paddedBounds.minX * virtualPageW,
            y: -paddedBounds.minY * virtualPageH,
            width: virtualPageW,
            height: virtualPageH)

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let rawRendered = UIGraphicsImageRenderer(
            size: CGSize(width: pixelW, height: pixelH),
            format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for layer in 0...3 {
                let inLayer = strokes.filter { min(3, max(0, self.inkLayer(for: $0))) == layer }
                for stroke in self.orderedLayerStrokes(inLayer, layer: layer) {
                    var clean = stroke
                    clean.noteParent = nil
                    clean.tapeRevealed = false
                    self.renderInk(clean, in: ctx, frame: virtualPageFrame,
                                   preview: false, stage: .export)
                }
            }
        }
        return ObjectsLibraryStore.tightTrimmedImage(rawRendered)
    }

    private func presentCreateObjectOverlay() {
        guard !selectedIDs.isEmpty,
              selectionDirectShape == nil,
              textSelectionMode == .none else { return }
        let compatible = ObjectsLibraryStore.compatibleObjectStrokes(from: selectedStrokes)
        guard !compatible.isEmpty,
              let rawBounds = SelectionGeometry.bounds(of: compatible, visualTextBounds: true),
              let renderBounds = compatibleVisualRenderBounds(for: compatible) else { return }

        // Render high-resolution transparent image once; reuse tightly trimmed copy for preview
        // AND for saving if "Zu einem Bild umwandeln" is enabled.
        guard let highResImage = renderCompatibleStrokesTransparentImage(
            compatible, paddedBounds: renderBounds, maxPixelDimension: 1200) else { return }
        let previewImage: UIImage
        if let cg = highResImage.cgImage, max(cg.width, cg.height) > 480 {
            let ratio = 480.0 / CGFloat(max(cg.width, cg.height))
            let sz = CGSize(width: max(1, (CGFloat(cg.width) * ratio).rounded()),
                            height: max(1, (CGFloat(cg.height) * ratio).rounded()))
            let fmt = UIGraphicsImageRendererFormat()
            fmt.opaque = false
            fmt.scale = 1
            previewImage = UIGraphicsImageRenderer(size: sz, format: fmt).image { _ in
                highResImage.draw(in: CGRect(origin: .zero, size: sz))
            }
        } else {
            previewImage = highResImage
        }

        let skippedCount = max(0, selectedStrokes.count - compatible.count)
        dismissBar3Windows()
        hideSqueezeRing()
        closeArrowheadBar(animated: false)
        createObjectOverlay?.removeFromSuperview()
        let overlay = CreateObjectOverlayView(
            previewImage: previewImage,
            skippedIncompatibleCount: skippedCount)
        overlay.frame = bounds
        overlay.alpha = 0
        overlay.onClose = { [weak self, weak overlay] in
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self?.createObjectOverlay === overlay {
                    self?.createObjectOverlay = nil
                    self?.updateFingerScrollViewTouchPolicy()
                    self?.updateHoverCursor()
                }
            })
        }
        overlay.onConfirm = { [weak self, weak overlay] convertToImage, destination in
            guard let self, let overlay else { return }
            guard let saved = ObjectsLibraryStore.shared.buildSavedObject(
                from: compatible,
                sourceBounds: rawBounds,
                previewImage: previewImage,
                highResImage: convertToImage ? highResImage : nil,
                convertToImage: convertToImage) else {
                self.showNotice("Objekt konnte nicht gesichert werden")
                return
            }
            let success: Bool
            switch destination {
            case .existingCategory(let categoryID):
                success = ObjectsLibraryStore.shared.addObject(saved, toCategoryID: categoryID)
            case .newCategory(let name):
                success = ObjectsLibraryStore.shared.createCategory(name: name, initialObject: saved) != nil
            }
            guard success else {
                self.showNotice("Limit erreicht – bitte andere Kategorie wählen")
                return
            }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self.createObjectOverlay === overlay {
                    self.createObjectOverlay = nil
                    self.updateFingerScrollViewTouchPolicy()
                    self.updateHoverCursor()
                }
            })
            self.showNotice("✓  Objekt gesichert")
        }
        insertSubview(overlay, belowSubview: hoverOverlay)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        createObjectOverlay = overlay
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        UIView.animate(withDuration: 0.18) { overlay.alpha = 1 }
    }

    private func insertSavedObject(_ object: SavedObject) {
        ObjectsLibraryStore.shared.recordRecentUsage(of: object.id)
        // V99 (#8): Insert object centered where the "Objekte" window was positioned (not fixed screen center).
        let screenCenter = imageInsertionAnchorScreenPoint()
        closePreparedPanel(restoreTool: false)

        // 1. Bundled stickers & converted image objects insert as crisp zoom-scaled images in Lasso Resize mode.
        if object.kind == .bundledSticker || object.kind == .customImage {
            guard let img = ObjectsLibraryStore.shared.insertableImage(for: object) else { return }
            insertCanvasImage(img, atScreenPoint: screenCenter)
            return
        }

        // 2. Editable elements object: restore embedded images, scale cleanly to current page zoom,
        //    center in visible window, append to page, and enter Lasso Resize mode!
        guard let storedStrokes = object.strokes, !storedStrokes.isEmpty else { return }
        ObjectsLibraryStore.shared.ensureEmbeddedImagesRegistered(for: object)

        let srcSize = object.sourceBoundsSize
        let pageW = max(1, pageFrame.width)
        let pageH = max(1, pageFrame.height)
        let screenW = srcSize.width * pageW
        let screenH = srcSize.height * pageH
        let maxScreenDim = max(screenW, screenH)
        let targetScreen = min(280, max(150, min(canvasRect.width, canvasRect.height) * 0.36))
        // Adapt object scale smoothly to current page zoom while keeping a balanced on-screen size.
        let scale: CGFloat
        if maxScreenDim > 1 {
            let clampedTarget = min(max(maxScreenDim, targetScreen * 0.55), targetScreen * 1.15)
            // When zoomed far in or out, adapt cleanly toward targetScreen so it always fits nicely in view.
            let desiredScreen = (maxScreenDim > targetScreen * 1.15 || maxScreenDim < targetScreen * 0.45)
                ? targetScreen
                : clampedTarget
            scale = max(0.15, min(6.0, desiredScreen / maxScreenDim))
        } else {
            scale = 1.0
        }

        var normW = srcSize.width * scale
        var normH = srcSize.height * scale
        let marginX = max(0.018, min(0.05, 14 / pageW))
        let marginY = max(0.014, min(0.04, 14 / pageH))
        let maxW = max(0.1, 1 - 2 * marginX)
        let maxH = max(0.1, 1 - 2 * marginY)
        var effectiveScale = scale
        if normW > maxW || normH > maxH {
            let fit = min(maxW / max(1e-4, normW), maxH / max(1e-4, normH))
            effectiveScale *= fit
            normW *= fit
            normH *= fit
        }

        let anchorNorm = normalized(screenCenter)
        var minX = anchorNorm.x - normW * 0.5
        var minY = anchorNorm.y - normH * 0.5
        minX = max(marginX, min(1 - marginX - normW, minX))
        minY = max(marginY, min(1 - marginY - normH, minY))

        let inserted: [InkStroke] = storedStrokes.map { raw in
            var copy = SelectionGeometry.transformed(raw, by: { pt in
                CGPoint(x: minX + pt.x * effectiveScale,
                        y: minY + pt.y * effectiveScale)
            }, keepShape: true)
            copy.id = UUID()
            copy.noteParent = nil
            copy.isLocked = false
            copy.tapeRevealed = false
            if !copy.isImage && !copy.isText {
                copy.appearance.widthMM = max(0.12, min(40.0, copy.appearance.widthMM * Double(effectiveScale)))
            }
            if copy.isText, var tData = copy.textData {
                let scaledFont = Int((CGFloat(tData.formatting.fontSize) * effectiveScale).rounded())
                tData.formatting.fontSize = max(8, min(160, scaledFont))
                copy.textData = tData
            }
            return copy
        }

        let before = page.strokes
        page.strokes.append(contentsOf: inserted)
        enforceLockedImagesAtBack()
        rebuildStrokeIndex()
        select(.lasso)
        selectedIDs = Set(inserted.map(\.id))
        selectionDirectShape = nil
        textSelectionMode = .none
        selectionResize = false
        if let box = SelectionGeometry.bounds(of: inserted, visualTextBounds: true) {
            selectionPath = [
                CGPoint(x: box.minX, y: box.minY),
                CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.maxX, y: box.maxY),
                CGPoint(x: box.minX, y: box.maxY)
            ]
        } else {
            selectionPath = []
        }
        performSelectionAction(.resize, feedback: false)
        commitSelectionMutation(before)
    }

    private func showNotice(_ text: String) {
        copyNotice.text = text
        let noticeFont: UIFont = copyNotice.font ?? AppTheme.futuraDemi(18)
        let textW: CGFloat = (text as NSString).size(withAttributes: [.font: noticeFont]).width
        let maxW: CGFloat = bounds.width - 32
        let pillW: CGFloat = max(144, min(maxW, ceil(textW) + 40))
        copyNotice.frame = CGRect(x: bounds.midX - pillW / 2, y: bounds.midY - 23,
                                  width: pillW, height: 46)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        copyNotice.isHidden = false
        copyTimer?.invalidate()
        copyTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in
            self?.copyNotice.isHidden = true
        }
    }

    private func showCopiedNotice() {
        showNotice("✓  Kopiert")
    }

    private func openImageCropWindow(for stroke: InkStroke) {
        guard stroke.isImage, let assetID = stroke.imageAssetID,
              let fullImage = ImageAssetStore.shared.fullImage(for: assetID) else { return }
        dismissBar3Windows()
        hideSqueezeRing()
        closeArrowheadBar(animated: false)
        imageCropOverlay?.removeFromSuperview()
        let origID = stroke.originalImageAssetID ?? assetID
        let origImage = ImageAssetStore.shared.fullImage(for: origID) ?? fullImage
        let wasModified = ImageGeometry.isModifiedFromOriginal(stroke)
        // V89/V90: Match crop modal orientation to the image's nearest 90° rotation on page.
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        let angle = ImageGeometry.rotationAngle(of: stroke, in: refFrame)
        let quarterTurns = Int((angle / (.pi / 2)).rounded())
        let overlay = ImageCropOverlayView(
            image: fullImage,
            originalImage: origImage,
            initialCropRect: stroke.imageCropRect,
            hasBeenModified: wasModified,
            displayQuarterTurns: quarterTurns)
        overlay.frame = bounds
        overlay.alpha = 0
        let targetID = stroke.id
        overlay.onCancel = { [weak self, weak overlay] in
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self?.imageCropOverlay === overlay {
                    self?.imageCropOverlay = nil
                    self?.updateFingerScrollViewTouchPolicy()
                    self?.updateHoverCursor()
                }
            })
        }
        overlay.onRestoreOriginal = { [weak self] in
            // V89: Restore original in-place WITHOUT closing the crop modal!
            guard let self else { return }
            if let idx = self.strokeIndex[targetID], self.page.strokes.indices.contains(idx) {
                let before = self.page.strokes
                let restored = ImageGeometry.restoringOriginal(for: self.page.strokes[idx])
                self.page.strokes[idx] = restored
                self.selectedIDs = [restored.id]
                self.selectionPath = ImageGeometry.corners(of: restored)
                self.selectionResize = true
                self.commitSelectionMutation(before)
                self.updateSelectionOverlay()
            }
        }
        overlay.onFinish = { [weak self, weak overlay] (result: ImageCropOverlayView.CropResult) in
            guard let self else { return }
            if let idx = self.strokeIndex[targetID], self.page.strokes.indices.contains(idx) {
                let before = self.page.strokes
                let updated: InkStroke
                switch result {
                case .standardRect(let newCrop):
                    updated = ImageGeometry.applyingCrop(newCrop, to: self.page.strokes[idx])
                case .processedImage(let newImage):
                    updated = ImageGeometry.applyingProcessedImage(newImage, to: self.page.strokes[idx])
                }
                self.page.strokes[idx] = updated
                self.selectedIDs = [updated.id]
                self.selectionPath = ImageGeometry.corners(of: updated)
                self.selectionResize = true
                self.commitSelectionMutation(before)
                self.updateSelectionOverlay()
            }
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self.imageCropOverlay === overlay {
                    self.imageCropOverlay = nil
                    self.updateFingerScrollViewTouchPolicy()
                    self.updateHoverCursor()
                }
            })
        }
        insertSubview(overlay, belowSubview: hoverOverlay)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        imageCropOverlay = overlay
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        UIView.animate(withDuration: 0.18) { overlay.alpha = 1 }
    }

    private func enforceLockedImagesAtBack() {
        var locked: [InkStroke] = []
        var unlocked: [InkStroke] = []
        locked.reserveCapacity(4)
        unlocked.reserveCapacity(page.strokes.count)
        for stroke in page.strokes {
            if stroke.isLocked { locked.append(stroke) }
            else { unlocked.append(stroke) }
        }
        guard !locked.isEmpty else { return }
        page.strokes = locked + unlocked
    }

    private func unlockLockedImage(withID strokeID: UUID) {
        let before = page.strokes
        guard let idx = indexOfStroke(withID: strokeID), page.strokes[idx].isLocked else { return }
        page.strokes[idx].isLocked = false
        enforceLockedImagesAtBack()
        commitSelectionMutation(before)
        refreshLockedImagesSettingsList()
    }

    private func unlockAllLockedImages() {
        let before = page.strokes
        var changed = false
        for i in page.strokes.indices where page.strokes[i].isLocked {
            page.strokes[i].isLocked = false
            changed = true
        }
        guard changed else { return }
        commitSelectionMutation(before)
        refreshLockedImagesSettingsList()
    }

    private func insertCanvasImage(_ image: UIImage, atScreenPoint screenAnchor: CGPoint) {
        systemImageImportDelivered = true
        let registered = ImageAssetStore.shared.register(image)
        let anchorNorm = normalized(screenAnchor)
        let stroke = ImageGeometry.make(assetID: registered.id,
                                        pixelSize: registered.pixelSize,
                                        anchorNormalized: anchorNorm,
                                        pageFrame: pageFrame,
                                        canvasRect: canvasRect)
        let before = page.strokes
        page.strokes.append(stroke)
        enforceLockedImagesAtBack()
        rebuildStrokeIndex()
        select(.lasso)
        selectSingleStroke(stroke.id)
        performSelectionAction(.resize, feedback: false)
        commitSelectionMutation(before)
    }

    private func beginSystemImageImport() -> UIViewController? {
        guard let root = window?.rootViewController else { return nil }
        pendingImageAnchorScreen = imageInsertionAnchorScreenPoint()
        systemImageImportDelivered = false
        closePreparedPanel(restoreTool: false)
        return root
    }

    private func openSystemPhotoPicker() {
        guard let root = beginSystemImageImport() else { return }
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 1
        // Allow normal photos, Live Photos (key frame), and screenshots; exclude videos.
        config.filter = .any(of: [.images, .livePhotos, .screenshots])
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        picker.presentationController?.delegate = self
        root.present(picker, animated: true)
    }

    private func openSystemCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            showNotice("Kamera auf diesem Gerät nicht verfügbar")
            return
        }
        guard let root = beginSystemImageImport() else { return }
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.mediaTypes = [UTType.image.identifier]
        camera.delegate = self
        camera.presentationController?.delegate = self
        root.present(camera, animated: true)
    }

    private func openDocumentScanner() {
        guard VNDocumentCameraViewController.isSupported else {
            showNotice("Dokument-Scanner nicht verfügbar")
            return
        }
        guard let root = beginSystemImageImport() else { return }
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = self
        scanner.presentationController?.delegate = self
        root.present(scanner, animated: true)
    }

    private func openFilesImagePicker() {
        guard let root = beginSystemImageImport() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        picker.presentationController?.delegate = self
        root.present(picker, animated: true)
    }

    private func openImagePlayground() {
        #if canImport(ImagePlayground)
        if #available(iOS 18.2, *), ImagePlaygroundViewController.isAvailable {
            guard let root = beginSystemImageImport() else { return }
            let controller = ImagePlaygroundViewController()
            let bridge = ImagePlaygroundBridge(
                onCreate: { [weak self] url in
                    guard let self else { return }
                    let anchor = self.pendingImageAnchorScreen ?? self.imageInsertionAnchorScreenPoint()
                    self.pendingImageAnchorScreen = nil
                    self.activeImagePlaygroundDelegate = nil
                    if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        self.insertCanvasImage(image, atScreenPoint: anchor)
                    } else {
                        self.restoreToolAfterPreparedPanel()
                    }
                },
                onCancel: { [weak self] in
                    guard let self else { return }
                    self.pendingImageAnchorScreen = nil
                    self.activeImagePlaygroundDelegate = nil
                    self.restoreToolAfterPreparedPanel()
                }
            )
            activeImagePlaygroundDelegate = bridge
            controller.delegate = bridge
            controller.presentationController?.delegate = self
            root.present(controller, animated: true)
        }
        #endif
    }

    private func showPasteContext(at point: CGPoint) {
        pastePoint = normalized(point)
        selectionMenuRequested = false
        pasteMenuVisible = true
        pasteMenuInteraction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil,
                                                                         sourcePoint: point))
    }

    private func eligibleForStrokeSettings(_ stroke: InkStroke) -> Bool {
        if stroke.isNote || stroke.isImage || stroke.isText { return false }
        if stroke.isTable { return true }
        // V99 (#6): ALL main-pen strokes (including Fountain & Brush ink & shapes) are eligible
        // for Lasso Stroke Settings and convert cleanly into Fineliner ("ballpoint") on edit.
        return stroke.tool == .drawShape || stroke.tool == .pencil || stroke.tool == .fineliner
    }

    private func editablePointShape(_ stroke: InkStroke) -> Bool {
        !stroke.isNote && !stroke.isImage && !stroke.isText && stroke.tool != .tape &&
            (stroke.shape != nil || stroke.wasPrecisionClipped || stroke.isClosedFragment)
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
                    .fold: "NoteFold", .unfold: "NoteUnfold",
                    .cropImage: "B06CropImage", .lockImages: "B01LockGreen",
                    .lineStartArrow: "B10LineStartGreen", .lineEndArrow: "B10LineEndGreen",
                    .textFontFamily: "B02FontGreen", .textLineSpacing: "B02LineSpacingGreen",
                    .textFormat: "B02TextFormatGreen", .textBoxStyle: "B05TextBoxStyleGreen"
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
            // V97 (#18): Always show ALL selection bar actions, graying out unavailable ones.
            let canText = selectionBar.allowsTextActions
            let canArrows = selectionBar.allowsArrowheadActions
            let canFold = selectionBar.noteAction == .fold
            let canUnfold = selectionBar.noteAction == .unfold
            let canCrop = selectionBar.allowsCropImage
            let canLock = selectedStrokes.contains(where: \.isImage)
            let canResize = !selectionResize && selectionBar.allowsResize
            let canPoints = selectionBar.allowsPointsMode
            let canRecolor = selectionBar.allowsRecolor
            let canStroke = selectionBar.allowsStrokeSettings
            let textGroup = UIMenu(options: .displayInline, children: [
                item(.textFontFamily, "Schriftart", "textformat", disabled: !canText),
                item(.textFontSize, "Schriftgröße", "textformat.size", disabled: !canText),
                item(.textFormat, "Formatierung", "bold.italic.underline", disabled: !canText),
                item(.textAlignment, "Ausrichtung", "text.alignleft", disabled: !canText),
                item(.textLineSpacing, "Zeilenabstand", "arrow.up.and.down.text.horizontal", disabled: !canText),
                item(.textBoxStyle, "Textfeld-Stil", "square.dashed", disabled: !canText)
            ])
            let specific = UIMenu(options: .displayInline, children: [
                item(.lineStartArrow, "Linienanfang", "arrow.left.to.line", disabled: !canArrows),
                item(.lineEndArrow, "Linienende", "arrow.right.to.line", disabled: !canArrows),
                item(.fold, "Einklappen", "NoteFold", disabled: !canFold),
                item(.unfold, "Ausklappen", "NoteUnfold", disabled: !canUnfold),
                item(.cropImage, "Bild zuschneiden", "crop", disabled: !canCrop),
                item(.lockImages, "Sperren", "lock.fill", disabled: !canLock),
                item(.resize, "Größe anpassen", "square.dashed.inset.filled", disabled: !canResize),
                item(.pointsMode, "Punkte verschieben", "circle.dotted", disabled: !canPoints),
                item(.recolor, "Farbe ändern", "paintpalette", disabled: !canRecolor),
                item(.strokeSettings, "Stiftdicke anpassen", "lineweight", disabled: !canStroke)
            ])
            let leading = UIMenu(options: .displayInline, children: [
                item(.cut, "Ausschneiden", "scissors"),
                item(.front, "Nach vorne", "square.3.layers.3d.top.filled"),
                item(.back, "Nach hinten", "square.3.layers.3d.bottom.filled")])
            let rest = UIMenu(options: .displayInline, children: [
                item(.copy, "Kopieren", "doc.on.doc"),
                item(.duplicate, "Duplizieren", "square.on.square"),
                item(.paste, "Einsetzen", "doc.on.clipboard", disabled: clipboard.isEmpty),
                item(.screenshot, "Bildschirmfoto", "camera.viewfinder"),
                item(.delete, "Löschen", "trash", destructive: true)])
            return UIMenu(children: [textGroup, specific, leading, rest])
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
            preparedButtons.map { $0.1 } + bar2UtilityButtons.map { $0.1 }
        let surfaces: [UIView] = [lassoHoverFrame, penHoverFrame, eraserHoverFrame] +
            preparedHoverFrames + bar2UtilityHoverFrames
        return buttons + surfaces + [lassoDivider, rightToolsDivider, lassoChevron, laserChevron]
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
            if !self.animatingSelectedTile { self.syncToolChevrons() }
            self.setNeedsLayout()
        }
    }

    private func syncToolChevrons() {
        let showLasso = preparedTool == nil && tool == .lasso
        let showLaser = preparedTool == .laser
        lassoChevron.isHidden = !showLasso
        lassoChevron.alpha = showLasso ? 1 : 0
        lassoChevron.transform = .identity
        laserChevron.isHidden = !showLaser
        laserChevron.alpha = showLaser ? 1 : 0
        laserChevron.transform = .identity
    }

    private func updateSelectedTilePress() {
        // Tool selection is morphing locally; don't let the incoming button's
        // UIKit highlight restart an animation on the shared white tile.
        if animatingSelectedTile || animatingReadOnlyMode { return }
        // V96 (#1): When Read-Only mode is active, animate the shared white pill
        // together with bar2Left[3] so the whole button shrinks and bounces back.
        let isPressed: Bool
        if isReadOnlyMode {
            isPressed = bar2Left[3].isHighlighted
        } else {
            let selectedButton = preparedTool.flatMap { kind in
                preparedButtons.first(where: { $0.0 == kind })?.1
            } ?? (tool == .eraser ? eraserButton : tool == .lasso ? lassoButton : penButton)
            isPressed = selectedButton.isHighlighted
        }
        let transform = isPressed
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectedTile.transform = transform
        }
    }

    private func updateSidebarTilePress() {
        guard isSidebarOpen else {
            sidebarSelectedTile.transform = .identity
            return
        }
        let transform = bar2Left[0].isHighlighted
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.sidebarSelectedTile.transform = transform
        }
    }

    private func toggleSidebar() {
        setSidebarOpen(!isSidebarOpen, animated: true)
    }

    private func setSidebarOpen(_ open: Bool, animated: Bool) {
        guard isSidebarOpen != open else { return }
        isSidebarOpen = open
        if open {
            pagesSidebar.isHidden = false
            insertSubview(pagesSidebar, belowSubview: barContainer)
            // Ensure initial off-screen left placement before animating in.
            let statusInset = resolvedStatusInset()
            let paperTop = upperGreenBaseHeight + secondBarHeight + statusInset
            let sw = sidebarWidth
            if pagesSidebar.frame.width < 1 || pagesSidebar.frame.origin.x < -sw - 1 {
                pagesSidebar.frame = CGRect(x: -sw, y: paperTop, width: sw,
                                            height: max(0, bounds.height - paperTop))
                pagesSidebar.layoutIfNeeded()
            }
        }
        bar2Left[0].suppressHoverHalo = open
        bar2Left[0].accessibilityTraits = open ? [.button, .selected] : .button
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.sidebarSelectedTile.alpha = open ? 1 : 0
                self.sidebarSelectedTile.transform = .identity
                self.setNeedsLayout()
                self.layoutIfNeeded()
            } completion: { [weak self] _ in
                guard let self else { return }
                if !self.isSidebarOpen {
                    self.pagesSidebar.isHidden = true
                }
                self.adoptFingerScrollViewState(self.fingerScrollView,
                                                allowsHighResolutionRefresh: true)
            }
        } else {
            sidebarSelectedTile.alpha = open ? 1 : 0
            sidebarSelectedTile.transform = .identity
            pagesSidebar.isHidden = !open
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    private func refreshSelection() {
        selectedTile.isHidden = false
        laserChevron.contentMode = .scaleAspectFit
        let light = UITraitCollection(userInterfaceStyle: .light)
        for (kind, button) in preparedButtons {
            let selected = kind == preparedTool
            button.setArtwork(BlattwerkArtwork.image(kind.icon, selected: selected, traits: light))
            button.backgroundColor = .clear // The same shared white tile as the main tools.
            button.isSelectedTool = selected
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        let lassoSelected = preparedTool == nil && tool == .lasso
        if !animatingSelectedTile && !animatingToolRow { syncToolChevrons() }
        setLassoIconInsets(selected: lassoSelected)
        setNeedsLayout()
        updateToolArtwork()
        for (button, isSelected) in [(lassoButton, lassoSelected),
                                     (penButton, preparedTool == nil && tool != .lasso && tool != .eraser),
                                     (eraserButton, preparedTool == nil && tool == .eraser)] {
            button.isSelectedTool = isSelected
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
        syncSqueezeRingState()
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
        let top = upperGreenBaseHeight + secondBarHeight + resolvedStatusInset()
        switch edge {
        case .top: return CGPoint(x: workspaceMidX, y: top + 3 + barHeight / 2)
        case .bottom: return CGPoint(x: workspaceMidX,
                                     y: bounds.maxY - safeAreaInsets.bottom - barHeight / 2 - 12)
        case .left: return CGPoint(x: workspaceLeft + barHeight / 2 + 12, y: bounds.midY)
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
        let showFormsDock = preparedTool == .forms && !square
        formsDock.isHidden = !showFormsDock
        formsDock.frame = floatingBar.bounds
        if showFormsDock {
            formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                              colorHex: FormsToolPreferences.shared.colorHex,
                              animated: false)
        }
        let showTextDock = preparedTool == .text && !square
        textDock.isHidden = !showTextDock
        if showTextDock {
            let side = edge == .left || edge == .right
            let angle = dockAngle(edge)
            textDock.transform = .identity
            textDock.bounds = CGRect(origin: .zero,
                                     size: side
                                     ? CGSize(width: floatingBar.bounds.height,
                                              height: floatingBar.bounds.width)
                                     : floatingBar.bounds.size)
            textDock.center = CGPoint(x: floatingBar.bounds.midX, y: floatingBar.bounds.midY)
            textDock.transform = CGAffineTransform(rotationAngle: -angle)
            refreshTextDock(vertical: side)
        }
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
        formsDock.setOrientation(square ? 0 : -dockAngle(edge))
        floatingIcon.transform = CGAffineTransform(rotationAngle: square ? 0 : -dockAngle(edge))
        floatingBar.transform = CGAffineTransform(rotationAngle: square ? 0 : dockAngle(edge))
    }

    private func offscreenCenter(for edge: DockEdge) -> CGPoint {
        let center = dockCenter(edge)
        switch edge {
        case .top: return CGPoint(x: center.x, y: -barHeight - 12)
        case .bottom: return CGPoint(x: center.x, y: bounds.maxY + barHeight + 12)
        case .left: return CGPoint(x: workspaceLeft - barHeight - 12, y: center.y)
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
                self.dismissBar3Windows()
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
                self.dismissBar3Windows()
            }
        }
        penDock.onAddColor = { [weak self] source in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: source.wasPressedByPencil)
            self.showPenPalette(for: self.activePenFamily, adding: true, from: source)
        }
        penDock.onReorder = { [weak self] from, to, button in
            guard let self else { return }
            self.closePenPanel(animated: true)
            self.closePopover(animated: true)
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
        syncSqueezeRingState()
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
    private func nearestViewController() -> UIViewController? {
        if let hostViewController { return hostViewController }
        var responder: UIResponder? = next
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return nil
    }

    // pointer geometry, shadow and animation as the eraser and Lasso windows.
    // Adding a child VC preserves its native UIKit controls and modal alerts,
    // without UIPopoverPresentationController intercepting Bar-2 taps.
    private func showPenPanel(_ panel: UIViewController & BubbleHostedPanel,
                              from source: UIView, forSelection: Bool = false,
                              forBar2Anchor: Bool = false,
                              anchorPointInSelf: CGPoint? = nil) {
        guard penPanel == nil,
              let owner = nearestViewController() ?? window?.rootViewController else { return }
        closePopover(animated: false)
        penBubbleEpoch += 1
        penPanel = panel
        updateHoverCursor()
        penSource = source
        penSelectionOnly = forSelection
        penBar2Anchor = forBar2Anchor
        penAnchorPointInSelf = anchorPointInSelf
        panel.onBubbleDismiss = { [weak self] in self?.closePenPanel() }
        owner.addChild(panel)
        panel.loadViewIfNeeded() // Resolve the actual height before showing.
        panel.view.autoresizingMask = []
        panel.onBubbleSizeChange = { [weak self] in self?.layoutPenPanel(animated: true) }
        penBubble.layer.removeAllAnimations()
        penBubble.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        penBubble.transform = .identity
        penBubble.contentView.contentInsetAdjustmentBehavior = .never
        penBubble.isHidden = false
        penBubble.isUserInteractionEnabled = true
        penBubble.alpha = 0
        // A previous closing animation can still be in flight when another
        // opener is tapped: never briefly show two panels in one bubble.
        closingPenView?.isHidden = true
        penBubble.contentView.contentOffset = .zero
        penBubble.contentView.addSubview(panel.view)
        panel.didMove(toParent: owner)
        bringSubviewToFront(penBubble)
        // V89: ALWAYS lay out frame at `.identity` transform BEFORE pinning anchor
        // and applying the intro scale transform — setting `.frame` while scaled
        // left `bounds.width == 0` -> NaN anchorPoint crash on first Text Bar 3 tap!
        layoutPenPanel(animated: false)
        penBubble.pinAnimationToPointer()
        penBubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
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
        let anchor: CGRect
        if let pt = penAnchorPointInSelf {
            anchor = CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)
        } else {
            anchor = source.convert(source.bounds, to: self)
        }
        let edge = (penSelectionOnly || penBar2Anchor || penAnchorPointInSelf != nil) ? DockEdge.top : floatingDock
        let side = edge == .left || edge == .right
        let width = min(panel.preferredContentSize.width + (side ? 16 : 8), bounds.width - 24)
        let desiredHeight = panel.preferredContentSize.height + 16
        let minY = (penSelectionOnly || penBar2Anchor || penAnchorPointInSelf != nil) ? max(canvasRect.minY + 4, safeAreaInsets.top + 5) :
            max(12, safeAreaInsets.top + 5)
        let bottomLimit = bounds.height - max(safeAreaInsets.bottom, activeKeyboardHeight) - 12
        let pointer: AccessoryBubble.PointerEdge
        let x: CGFloat, y: CGFloat, height: CGFloat
        switch edge {
        case .left:
            height = min(desiredHeight, max(160, bottomLimit - minY))
            let maxY = max(minY, bottomLimit - height)
            pointer = .left
            x = min(bounds.width - width - 12, max(workspaceLeft + 12, anchor.maxX + 10))
            y = min(maxY, max(minY, anchor.midY - height / 2))
        case .right:
            height = min(desiredHeight, max(160, bottomLimit - minY))
            let maxY = max(minY, bottomLimit - height)
            pointer = .right
            x = max(workspaceLeft + 12, anchor.minX - width - 10)
            y = min(maxY, max(minY, anchor.midY - height / 2))
        case .top, .bottom:
            let spaceBelow = max(0, bottomLimit - (anchor.maxY + 9))
            let spaceAbove = max(0, (anchor.minY - 9) - minY)
            // V91 (#35) & V100 (#8): Point-anchored speech bubbles (e.g. Dynamic Point deletion)
            // ALWAYS prefer opening directly ABOVE the tapped point; Selection Bar popovers open
            // away from the selection; Bar 2 / Timer popovers open downward below their source.
            let preferUpward: Bool
            if penAnchorPointInSelf != nil {
                preferUpward = true
            } else if penBar2Anchor {
                preferUpward = false
            } else if penSelectionOnly, let selBounds = SelectionGeometry.bounds(of: selectedStrokes) {
                let selScreen = selectionOverlay.screen(selBounds)
                preferUpward = anchor.midY < selScreen.midY
            } else {
                preferUpward = (floatingDock == .bottom)
            }
            let below: Bool
            if preferUpward {
                if spaceAbove >= desiredHeight { below = false }
                else if spaceBelow >= desiredHeight { below = true }
                else { below = spaceBelow > spaceAbove }
            } else {
                if spaceBelow >= desiredHeight { below = true }
                else if spaceAbove >= desiredHeight { below = false }
                else { below = spaceBelow >= spaceAbove }
            }
            let available = max(120, below ? spaceBelow : spaceAbove)
            height = min(desiredHeight, available)
            let maxY = max(minY, bottomLimit - height)
            pointer = below ? .top : .bottom
            let minLeft = penBar2Anchor ? 12 : (workspaceLeft + 12)
            x = min(bounds.width - width - 12, max(minLeft, anchor.midX - width / 2))
            y = min(maxY, max(minY, below ? anchor.maxY + 9 : anchor.minY - height - 9))
        }
        let target = CGRect(x: x, y: y, width: width, height: height)
        // V96 (#5): Keep Bar 2 "..." ("Mehr") popover arrow centered right under the button
        // with compact corner rounding so the arrow never collides with the corner.
        penBubble.prefersExactPointerPosition = penBar2Anchor
        penBubble.pointerEdge = pointer
        penBubble.pointerX = anchor.midX - target.minX
        penBubble.pointerY = anchor.midY - target.minY
        // penBubble.clipsContentToBody insets contentView to the rounded bubble
        // body (excluding the 12pt pointer), so panel content starts cleanly
        // inside body coordinates and never overflows the bottom border.
        let bodyWidth = side ? max(1, width - 12) : width
        let bodyHeight = side ? height : max(1, height - 12)
        let padX: CGFloat = side ? 2 : 4
        let padY: CGFloat = 0
        let panelWidth = max(1, bodyWidth - 2 * padX)
        let panelHeight: CGFloat
        if panel is SelectionListViewController {
            panelHeight = min(panel.preferredContentSize.height, max(80, bodyHeight))
        } else {
            panelHeight = panel.preferredContentSize.height
        }
        panel.view.frame = CGRect(x: padX, y: padY,
                                  width: panelWidth, height: panelHeight)
        penBubble.contentView.contentSize = CGSize(width: bodyWidth,
            height: max(bodyHeight, padY + panelHeight + (panel is SelectionListViewController ? 0 : 8)))
        penBubble.contentView.isScrollEnabled = !(panel is SelectionListViewController) &&
            (padY + panelHeight + 8) > bodyHeight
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

    // MARK: - V93 Bar 2 "Mehr" Popover & "Nur lesen" Read-Only Mode

    private func toggleMorePopover() {
        if penPanel is MorePopoverViewController {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closePreparedPanel(restoreTool: false)
        hideSqueezeRing()
        let anchor = bar2Right[2].convert(bar2Right[2].bounds, to: self)
        let bottomLimit = bounds.height - safeAreaInsets.bottom - 12
        let availHeight = max(260, bottomLimit - (anchor.maxY + 9) - 16)
        let panel = MorePopoverViewController(height: availHeight)
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        showPenPanel(panel, from: bar2Right[2], forSelection: false, forBar2Anchor: true)
    }

    private func centerBar2ToolViews() -> [UIView] {
        var views: [UIView] = [lassoButton, lassoDivider, penButton, eraserButton,
                               lassoHoverFrame, penHoverFrame, eraserHoverFrame,
                               rightToolsDivider]
        views.append(contentsOf: preparedButtons.map { $0.1 })
        views.append(contentsOf: preparedHoverFrames)
        // V100 (#13): Keep Zeitmesser (`G12Timer`) button & its hover frame active in Read-Only mode!
        for (idx, (kind, button)) in bar2UtilityButtons.enumerated() where kind != .timer {
            views.append(button)
            if bar2UtilityHoverFrames.indices.contains(idx) {
                views.append(bar2UtilityHoverFrames[idx])
            }
        }
        return views
    }

    private func expandedReadOnlyButtonFrame() -> CGRect {
        let x: CGFloat = 13 + 3 * 43
        return CGRect(x: x, y: 3, width: 110, height: 40)
    }

    private func toggleReadOnlyMode() {
        let entering = !isReadOnlyMode
        isReadOnlyMode = entering

        let readOnlyBtn = bar2Left[3]
        let centerTools = centerBar2ToolViews()
        let selectedCenterButton: UIView = preparedTool.flatMap { kind in
            preparedButtons.first(where: { $0.0 == kind })?.1
        } ?? (tool == .lasso ? lassoButton : tool == .eraser ? eraserButton : penButton)

        if entering {
            // Commit any live editing, clear selections, dismiss popovers & squeeze ring.
            if editingTextStrokeID != nil {
                commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
            }
            if !selectedIDs.isEmpty { clearSelection() }
            closePenPanel(animated: true)
            closePopover(animated: true)
            closePreparedPanel(restoreTool: false)
            createObjectOverlay?.removeFromSuperview()
            createObjectOverlay = nil
            hideSqueezeRing()
            pasteMenuInteraction.dismissMenu()
            pasteMenuVisible = false
            activePencil = nil
            activeFormsTouch = nil
            formsPreviewStroke = nil
            lassoTouch = nil
            laserTouch = nil
            transformTouch = nil

            // Allow Apple Pencil to pan/scroll the paper identically to a finger!
            fingerScrollView.allowsPencilScrolling = true
            fingerScrollView.panGestureRecognizer.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue)
            ]
            updateFingerScrollViewTouchPolicy()
            updateHoverCursor()

            for v in centerTools { v.isUserInteractionEnabled = false }
            floatingBar.isUserInteractionEnabled = false
            historyBar.isUserInteractionEnabled = false

            // Clear any active touch-release scale transform on `readOnlyBtn` before
            // mutating its frame so UIKit never shifts/flings it horizontally.
            let compactBtnFrame = CGRect(x: 13 + 3 * 43, y: 4, width: 42, height: 38)
            readOnlyBtn.layer.removeAllAnimations()
            readOnlyBtn.transform = .identity
            readOnlyBtn.frame = compactBtnFrame

            let oldTile = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
            selectedTile.layer.removeAllAnimations()
            selectedTile.transform = .identity
            selectedTileEpoch &+= 1
            let epoch = selectedTileEpoch
            animatingReadOnlyMode = true
            selectedTile.frame = oldTile
            selectedTile.isHidden = false

            let targetPill = expandedReadOnlyButtonFrame()
            readOnlyBtn.suppressHoverHalo = true
            readOnlyBtn.leadingGlyphInset = 7
            readOnlyLabel.frame = CGRect(x: 38, y: 0, width: targetPill.width - 46, height: targetPill.height)

            // Calm, direct ease-in-out glide (zero spring overshoot to the left!).
            UIView.animate(withDuration: 0.28, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectedTile.frame = targetPill
                readOnlyBtn.frame = targetPill
                readOnlyBtn.layoutIfNeeded()
                self.readOnlyLabel.alpha = 1
                for v in centerTools { v.alpha = 0 }
                self.floatingBar.alpha = 0
                self.historyBar.alpha = 0
            } completion: { _ in
                guard self.selectedTileEpoch == epoch else { return }
                self.animatingReadOnlyMode = false
            }
        } else {
            // Restore normal finger-only scroll & Pencil tool interaction.
            fingerScrollView.allowsPencilScrolling = false
            fingerScrollView.panGestureRecognizer.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue)
            ]
            updateFingerScrollViewTouchPolicy()

            let pillFrame = expandedReadOnlyButtonFrame()
            readOnlyBtn.layer.removeAllAnimations()
            readOnlyBtn.transform = .identity
            readOnlyBtn.frame = pillFrame

            let oldTile = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
            selectedTile.layer.removeAllAnimations()
            selectedTile.transform = .identity
            selectedTileEpoch &+= 1
            let epoch = selectedTileEpoch
            animatingReadOnlyMode = true
            selectedTile.frame = oldTile

            let compactBtnFrame = CGRect(x: 13 + 3 * 43, y: 4, width: 42, height: 38)
            let targetToolTile = selectedCenterButton.frame.insetBy(dx: 1, dy: 1)
            readOnlyBtn.suppressHoverHalo = false
            readOnlyBtn.leadingGlyphInset = nil

            for v in centerTools {
                if v !== lassoHoverFrame && v !== penHoverFrame && v !== eraserHoverFrame &&
                   !preparedHoverFrames.contains(where: { $0 === v }) &&
                   !bar2UtilityHoverFrames.contains(where: { $0 === v }) {
                    v.isUserInteractionEnabled = true
                }
            }
            floatingBar.isUserInteractionEnabled = true
            historyBar.isUserInteractionEnabled = true

            UIView.animate(withDuration: 0.28, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectedTile.frame = targetToolTile
                readOnlyBtn.frame = compactBtnFrame
                readOnlyBtn.layoutIfNeeded()
                self.readOnlyLabel.alpha = 0
                for v in centerTools {
                    if v === self.lassoHoverFrame || v === self.penHoverFrame ||
                       v === self.eraserHoverFrame ||
                       self.preparedHoverFrames.contains(where: { $0 === v }) ||
                       self.bar2UtilityHoverFrames.contains(where: { $0 === v }) {
                        v.alpha = 0
                    } else {
                        v.alpha = 1
                    }
                }
                self.floatingBar.alpha = 1
                self.historyBar.alpha = 1
            } completion: { _ in
                guard self.selectedTileEpoch == epoch else { return }
                self.animatingReadOnlyMode = false
                self.updateHoverCursor()
                self.setNeedsLayout()
            }
        }
    }

    private func closePenPanel(animated: Bool = true) {
        guard let panel = penPanel else { return }
        (panel as? SelectionStrokeSettingsViewController)?.finishChanges()
        penPanel = nil
        penSource = nil
        penBar2Anchor = false
        penAnchorPointInSelf = nil
        if selectionOverlay.tappedDynamicPointIndex != nil {
            selectionOverlay.tappedDynamicPointIndex = nil
            selectionOverlay.setNeedsDisplay()
        }
        if activeTextPopoverControl != nil {
            activeTextPopoverControl = nil
            refreshTextDock()
        }
        if activeSelectionTextAction != nil {
            activeSelectionTextAction = nil
            if selectionBar.allowsTextActions,
               let fmt = (editingTextStrokeID != nil ? activeTextFormatting : selectedStrokes.first?.textData?.formatting) {
                selectionBar.updateTextActionVisuals(formatting: fmt, activeAction: nil)
            }
        }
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
            self.penBubble.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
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
        panel.hasCoveredTapes = page.strokes.contains { $0.tool == .tape && !$0.tapeRevealed }
        panel.hasRevealedTapes = page.strokes.contains { $0.tool == .tape && $0.tapeRevealed }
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
        panel.onRevealAllTapes = { [weak self] in
            self?.setAllTapesRevealed(true)
        }
        panel.onHideAllTapes = { [weak self] in
            self?.setAllTapesRevealed(false)
        }
        showPenPanel(panel, from: source)
    }

    private func setAllTapesRevealed(_ revealed: Bool) {
        let before = page.strokes
        let previousSuppress = suppressPencilKitModelSync
        if pencilKitProjection.superview != nil { suppressPencilKitModelSync = true }
        var changed = false
        for i in page.strokes.indices where page.strokes[i].tool == .tape {
            if page.strokes[i].tapeRevealed != revealed {
                page.strokes[i].tapeRevealed = revealed
                changed = true
            }
        }
        suppressPencilKitModelSync = previousSuppress
        guard changed else { return }
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: before, to: page.strokes) {
            let dirty = changedRegion(before: before, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                rebuildInkLayers()
            }
        }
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
                // V100 (#10): Recoloring a table (or selection containing a table) must NEVER
                // overwrite any Pen tool's active palette color!
                if !self.selectedStrokes.contains(where: \.isTable) {
                    self.penSettings.edit(family) { options in
                        options.colors[options.activeColor] = hex
                    }
                }
                self.recolorSelection(hex)
                self.closePenPanel(animated: true)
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
            // V99 (#11): If fill transparency is turned off (0%), automatically re-enable the outline.
            if step == 0 && page.strokes[index].appearance.hideOutline {
                page.strokes[index].appearance.hideOutline = false
            }
        }
        commitSelectionMutation(before)
    }

    private func recolorSelection(_ hex: String) {
        guard !selectedIDs.isEmpty else { return }
        let before = page.strokes
        for index in page.strokes.indices where selectedIDs.contains(page.strokes[index].id) {
            if page.strokes[index].isNote { continue }
            page.strokes[index].appearance.color = hex
            if page.strokes[index].isText {
                page.strokes[index].textData?.formatting.colorHex = hex
                // V89: Clear inline color overrides so the entire text box adopts the color cleanly.
                page.strokes[index].textData?.clearInlineOverrides(color: true)
            }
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
        if gestureRecognizer.view === fingerScrollView {
            guard touch.type == .direct, activePencil == nil, scrubOriginal == nil else {
                return false
            }
            let point = touch.location(in: self)
            if editingTextStrokeID != nil && isPointInsideTextEditor(point) {
                return false
            }
            if barContainer.frame.contains(point) ||
               (!floatingBar.isHidden && floatingBar.frame.contains(point)) ||
               historyBar.frame.contains(point) ||
               (!selectionBar.isHidden && selectionBar.frame.contains(point)) ||
               (penPanel != nil && penBubble.frame.contains(point)) ||
               (openPopover != nil && popover.frame.contains(point)) ||
               (preparedPanelKind != nil && preparedPanel.frame.contains(point)) {
                return false
            }
            return true
        }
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if gestureRecognizer.view === fingerScrollView &&
           (other === fingerScrollView.panGestureRecognizer ||
            other === fingerScrollView.pinchGestureRecognizer) {
            return true
        }
        return false
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // V99 (#7): Never begin any canvas gesture (pan/pinch/dock/tap) while a large modal is open.
        if hasActiveModalWindow { return false }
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
        let statusInset = resolvedStatusInset()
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
            if index == 0 {
                // V97 (#9): Square frame matching Bar 2 tool buttons so sidebarSelectedTile
                // is an exact square (40×40) identical to selectedTile.
                let ySquare = (secondBarHeight - buttonSize) * 0.5
                button.frame = CGRect(x: 13, y: ySquare, width: buttonSize, height: buttonSize)
            } else if index == 3 && isReadOnlyMode {
                if !animatingReadOnlyMode {
                    let pill = expandedReadOnlyButtonFrame()
                    button.frame = pill
                    readOnlyLabel.frame = CGRect(x: 38, y: 0, width: pill.width - 46, height: pill.height)
                }
            } else if !(index == 3 && animatingReadOnlyMode) {
                button.frame = CGRect(x: 13 + CGFloat(index) * 43, y: barButtonY,
                                      width: buttonSize, height: buttonSize - 4)
            }
        }
        sidebarSelectedTile.layer.cornerRadius = 13
        sidebarSelectedTile.frame = bar2Left[0].frame.insetBy(dx: 1, dy: 1)
        sidebarSelectedTile.alpha = isSidebarOpen ? 1 : 0
        for (index, button) in bar2Right.enumerated() {
            button.frame = CGRect(x: bounds.width - 13 - CGFloat(bar2Right.count - index) * 43,
                                  y: barButtonY, width: buttonSize, height: buttonSize - 4)
        }
        // V97 (#13): Shift Home button cleanly to the right of Apple's top-left iPad window controls
        // whenever running in windowed / Stage Manager / iPadOS 26 window mode.
        let homeX: CGFloat = hasTopLeftWindowControls() ? 84 : 15
        let homeY: CGFloat = max(4, upperHeight - 36)
        homeButton.frame = CGRect(x: homeX, y: homeY, width: 32, height: 32)
        // All 9 tools + right divider + 4 utility buttons share one centered row with equal gaps.
        // Scale down gracefully on narrower portrait iPads so nothing overlaps left/right nav buttons.
        if !animatingToolRow {
        let maxSideReserve: CGFloat = 192
        let availableCenter = max(260, bounds.width - maxSideReserve * 2)
        let gap: CGFloat = bounds.width < 920 ? 2 : (bounds.width < 1020 ? 3 : 5)
        let rawSide: CGFloat = bounds.width < 1000
            ? max(28, min(42, floor((availableCenter - 14 - 14 * gap) / 13)))
            : 42
        let toolSide: CGFloat = rawSide
        let activeExtra: CGFloat = toolSide >= 38 ? 14 : 12
        let lassoWidth: CGFloat = tool == .lasso && preparedTool == nil ? (toolSide + activeExtra) : toolSide
        let laserWidth: CGFloat = preparedTool == .laser ? (toolSide + activeExtra) : toolSide
        let utilCount = CGFloat(bar2UtilityButtons.count + 1) // Zoomansicht, Lineal, Tabelle, Zeitmesser
        let total = lassoWidth + laserWidth + toolSide * (7 + utilCount) + gap * (10 + utilCount)
        var x = (bounds.width - total) / 2
        let y = (secondBarHeight - toolSide) / 2
        if !animatingLassoWidth { lassoButton.frame = CGRect(x: x, y: y, width: lassoWidth, height: toolSide) }
        x += lassoWidth + 2 * gap
        penButton.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
        x += toolSide + gap
        eraserButton.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
        x += toolSide + gap
        for (index, (kind, button)) in preparedButtons.enumerated() where kind != .table {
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
        // V97 (#17) / V98 (#12): Divider after Laser Pointer + right utility row:
        // [Zoomansicht, Lineal, Tabelle (PreparedTool.table), Zeitmesser].
        rightToolsDivider.isHidden = false
        rightToolsDivider.frame = CGRect(x: x - 0.5, y: 9, width: 1, height: 28)
        x += gap
        let tableEntryIndex = preparedButtons.firstIndex(where: { $0.0 == .table })
        for (index, (kind, button)) in bar2UtilityButtons.enumerated() {
            if kind == .timer, let tIdx = tableEntryIndex {
                let tableBtn = preparedButtons[tIdx].1
                tableBtn.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
                preparedHoverFrames[tIdx].frame = tableBtn.frame.insetBy(dx: 1, dy: 1)
                x += toolSide + gap
            }
            button.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
            bar2UtilityHoverFrames[index].frame = button.frame.insetBy(dx: 1, dy: 1)
            if kind == .timer {
                let tileRect = button.frame.insetBy(dx: 1, dy: 1)
                timerSelectedTile.bounds = CGRect(origin: .zero, size: tileRect.size)
                timerSelectedTile.center = CGPoint(x: tileRect.midX, y: tileRect.midY)
                timerSelectedTile.layer.cornerRadius = min(13, tileRect.height * 0.32)
            }
            x += toolSide + gap
        }
        if !animatingLassoWidth {
            lassoChevron.frame = CGRect(x: lassoWidth - 18, y: (toolSide - 12) / 2,
                                        width: 12, height: 12)
        }
        lassoDivider.isHidden = false
        lassoDivider.frame = CGRect(x: penButton.frame.minX - gap - 0.5,
                                   y: 9, width: 1, height: 28)
        if !animatingLassoWidth {
            lassoHoverFrame.frame = lassoButton.frame.insetBy(dx: 1, dy: 1)
        }
        penHoverFrame.frame = penButton.frame.insetBy(dx: 1, dy: 1)
        eraserHoverFrame.frame = eraserButton.frame.insetBy(dx: 1, dy: 1)
        let selectedButton = preparedTool.flatMap { kind in
            preparedButtons.first(where: { $0.0 == kind })?.1
        } ?? (tool == .lasso ? lassoButton : tool == .eraser ? eraserButton : penButton)
        if !animatingSelectedTile && !animatingReadOnlyMode {
            selectedTile.frame = isReadOnlyMode
                ? expandedReadOnlyButtonFrame()
                : selectedButton.frame.insetBy(dx: 1, dy: 1)
            syncToolChevrons()
        }
        selectedTile.isHidden = false
        }
        // Fixed 2:1 sibling of the movable bar; never receives the dock pan.
        let historyWidth = 2 * barHeight
        if scrubOriginal == nil && !restoringHistoryBar {
            let canonical = canonicalHistoryFrames()
            historyBar.frame = canonical.rail
            undoButton.frame = canonical.undo
            redoButton.frame = canonical.redo
        }
        if !animatingTimerBar {
            layoutTimerBar(animated: false)
        }
        _ = historyWidth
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
        screenshotOverlay?.frame = bounds
        imageCropOverlay?.frame = bounds
        createObjectOverlay?.frame = bounds
        let noticeW = max(144, copyNotice.frame.width)
        copyNotice.frame = CGRect(x: workspaceMidX - noticeW / 2, y: bounds.midY - 23,
                                  width: noticeW, height: 46)
        layoutTableOverflowBanner()
        let paperTop = upperGreenBaseHeight + secondBarHeight + statusInset
        let sw = sidebarWidth
        pagesSidebar.frame = CGRect(
            x: isSidebarOpen ? 0 : -sw,
            y: paperTop,
            width: sw,
            height: max(0, bounds.height - paperTop))
        hoverOverlay.frame = bounds
        previewOverlay.frame = bounds
        laserOverlay.frame = bounds
        if preparedPanelKind != nil { layoutPreparedPanel() }
        if !undoTimeline.isHidden && !restoringHistoryBar { layoutUndoTimeline() }
        if !squeezeRing.isHidden && !isSqueezeMoveDragging {
            clampSqueezeRingToWindowBounds(animated: false)
        }
        // Never recompute/recenter the page because the accessory has moved.
        // Only a real viewport/safe-area/sidebar change may alter the paper geometry.
        if canvasLayoutSize != bounds.size || canvasLayoutStatusInset != statusInset ||
           canvasLayoutBottomInset != safeAreaInsets.bottom ||
           canvasLayoutSidebarWidth != activeSidebarWidth {
            canvasLayoutSize = bounds.size
            canvasLayoutStatusInset = statusInset
            canvasLayoutBottomInset = safeAreaInsets.bottom
            canvasLayoutSidebarWidth = activeSidebarWidth
            // Bar 3 is an overlay, not a permanent dead strip in the page.
            // V97 (#10): Extend canvasRect cleanly all the way to the bottom edge (no bottom clipping bar).
            // V97 (#9): Keep A5 pageSize anchored to full viewport bounds so opening/closing the sidebar
            // shifts the page smoothly without altering its base scale or triggering zoom jumps.
            canvasRect = CGRect(x: workspaceLeft, y: paperTop, width: workspaceWidth,
                                height: max(0, bounds.height - paperTop))
            let fullAvailableWidth = max(1, bounds.width - 64)
            let fullAvailableHeight = max(1, canvasRect.height - 58)
            let width = min(fullAvailableWidth, fullAvailableHeight * 148 / 210)
            pageSize = CGSize(width: width, height: width * 210 / 148)
            if fingers.isEmpty { pan = constrained(pan); gesturePan = pan }
            if inkLayerCount < 0 { rebuildInkLayers() }
            setNeedsDisplay()
            updateHoverCursor()
        }
        syncFingerScrollViewGeometry()
        updatePencilKitSurfaceGeometry()
        updateLaserVisibleRegion()
        updateSelectionOverlay()
    }

    private func updateFingerScrollViewTouchPolicy() {
        fingerScrollView.allowsPencilScrolling = isReadOnlyMode && !hasActiveModalWindow
        // V99 (#7): Completely block finger pan/zoom on background canvas while a large modal window is open.
        fingerScrollView.shouldBlockFingerNavigation = hasActiveModalWindow || (!isReadOnlyMode && activePencil != nil)
        // V84: Allow finger pan/zoom behind an active selection; direct selection
        // dragging is claimed per-point via shouldClaimDirectTouchAtPoint.
        fingerScrollView.shouldPassThroughAllTouches =
            hasActiveModalWindow || penPanel != nil || openPopover != nil || preparedPanelKind != nil
    }

    private func pointHitsActiveSelectionControlOrBody(_ location: CGPoint) -> Bool {
        guard !hasActiveModalWindow else { return false }
        guard !selectedIDs.isEmpty, editingTextStrokeID == nil, textSelectionMode != .textEdit else {
            return false
        }
        // V100 (#12): Claim direct finger drags on any Table Resize control / gridline / body.
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
            if selectionResize {
                if hitTableResizeControl(at: location, for: td) != nil { return true }
                return TableGeometry.hitTestLine(screenPoint: location, table: td,
                                                 pageFrame: pageFrame, tolerancePt: 15)
            }
            return td.bounds.contains(normalized(location)) ||
                TableGeometry.hitTestLine(screenPoint: location, table: td,
                                          pageFrame: pageFrame, tolerancePt: 15)
        }
        if selectionResize {
            if let rot = selectionOverlay.rotationHandle(),
               hypot(rot.x - location.x, rot.y - location.y) < 26 {
                return true
            }
            let handles = selectionOverlay.resizeHandles()
            for idx in selectionOverlay.visibleResizeHandleIndices() where handles.indices.contains(idx) {
                if hypot(handles[idx].x - location.x, handles[idx].y - location.y) < 24 {
                    return true
                }
            }
        } else if selectionDirectShape != nil {
            for handle in selectionOverlay.shapeHandles.map(selectionOverlay.screen) {
                if hypot(handle.x - location.x, handle.y - location.y) < 24 {
                    return true
                }
            }
        }
        return canvasRect.contains(location) && selectionContains(normalized(location))
    }

    private func setSelectionHiddenForNavigation(_ hidden: Bool) {
        guard selectionHiddenForNavigation != hidden else { return }
        selectionHiddenForNavigation = hidden
        if hidden {
            selectionOverlay.isHidden = true
            setSelectionBarVisible(false)
            if penSelectionOnly && penPanel != nil { closePenPanel(animated: false) }
        } else {
            updateSelectionOverlay()
        }
    }

    private func restoreSelectionAfterNavigationIfSettled() {
        guard selectionHiddenForNavigation,
              !settlingFingerScrollInsets,
              !fingerScrollView.isDragging,
              !fingerScrollView.isDecelerating,
              !fingerScrollView.isZooming,
              !fingerScrollView.isZoomBouncing,
              fingers.isEmpty else { return }
        setSelectionHiddenForNavigation(false)
    }

    @objc private func handleFingerCanvasTap(_ gesture: UITapGestureRecognizer) {
        // V99 (#7): Ignore all background canvas taps while any large modal window is open.
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard gesture.state == .ended, activePencil == nil, scrubOriginal == nil,
              !fingerScrollView.isDragging, !fingerScrollView.isZooming,
              !pasteMenuVisible else { return }
        let location = gesture.location(in: self)
        if !timerBar.isHidden && timerBar.frame.contains(location) { return }
        let onPage = containsPage(location)
        // V87 (#2): Allow interacting with protruding Lasso objects & handles
        // outside the paper margin anywhere within `canvasRect`.
        guard canvasRect.contains(location) else {
            if !selectedIDs.isEmpty { clearSelection() }
            return
        }
        let point = normalized(location)
        // 1. Folded Sticky Note: single tap in ANY tool unfolds it immediately.
        if onPage, let found = note(at: point), found.noteCollapsed {
            toggleNote(found.id)
            return
        }
        // 2. Text tool / active inline text editing (V92 Two-Step Tap-Outside + Red Pin).
        if editingTextStrokeID != nil {
            if isPointInsideTextEditor(location) ||
               (!selectionBar.isHidden && selectionBar.frame.contains(location)) ||
               (penPanel != nil && penBubble.frame.contains(location)) {
                return
            }
            // First tap outside in `.textEdit`: commit text & transition smoothly to `.textBoxEdit`!
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
            return
        }
        if preparedTool == .text {
            guard onPage else { return }
            if let existingID = hitTextStroke(at: point, among: page.strokes) {
                returnToTextToolWhenCleared = isTextToolPinned
                beginEditingTextStroke(withID: existingID, newlyCreated: false, tapScreenPoint: location)
            } else {
                createAndEditTextBox(at: location)
            }
            return
        }
        // 3. Notes tool on empty paper: place square Sticky Note and switch to Lasso Resize.
        if preparedTool == .note {
            guard onPage else { return }
            if let existing = note(at: point) {
                let targetID = resolveNoteTapTarget(at: point, note: existing, hitRadiusPoints: 12)
                select(.lasso)
                if indexedStroke(withID: targetID)?.isText == true {
                    enterTextBoxEdit(for: targetID)
                } else {
                    selectSingleStroke(targetID)
                    if targetID == existing.id { performSelectionAction(.resize, feedback: false) }
                }
            } else {
                placeStickyNote(at: location)
            }
            return
        }
        // 3b. V96 (#12) & V97 (#15): Forms tool shape placement on single tap;
        // line subtools (mixed, roundLines, angularLines) fall through so tapping
        // any existing curve/elbow/shape enters Edit Points immediately.
        if preparedTool == .forms && FormsToolPreferences.shared.selectedSubTool.isShapeTool {
            guard onPage else { return }
            placeFormsShapeByTap(at: location)
            return
        }
        // 3. Tape tap in ANY tool toggles reveal/hide.
        if handleTapeTap(at: point, pencil: false) {
            if !selectedIDs.isEmpty { clearSelection() }
            return
        }
        // 4. Active selection: second tap on Textfeld bearbeiten -> Text bearbeiten;
        //    tapping outside clears it (returning to Text tool if Red Pin is active!).
        if !selectedIDs.isEmpty {
            if textSelectionMode == .textBoxEdit, selectedIDs.count == 1,
               let id = selectedIDs.first, selectionContains(point) {
                beginEditingTextStroke(withID: id, newlyCreated: false, tapScreenPoint: location)
                return
            }
            if !selectionContains(point) {
                let returnToText = textSelectionMode == .textBoxEdit &&
                    returnToTextToolWhenCleared && isTextToolPinned
                clearSelection()
                if returnToText { returnToTextToolPreservingPin() }
            }
            return
        }
        // 4b & 5. V92 Unified Layer Order: compare topmost paper Text Box vs Sticky Note!
        if onPage {
            let topNote = note(at: point)
            let topText = hitTextStroke(at: point, among: page.strokes.filter { $0.noteParent == nil })
            let topNoteIdx = topNote.flatMap { indexedNoteIndex(withID: $0.id) } ?? -1
            let topTextIdx = topText.flatMap { indexOfStroke(withID: $0) } ?? -1
            if let textHit = topText, topTextIdx > topNoteIdx {
                select(.lasso)
                enterTextBoxEdit(for: textHit)
                return
            }
            if let found = topNote {
                let targetID = resolveNoteTapTarget(at: point, note: found, hitRadiusPoints: 12)
                select(.lasso)
                if indexedStroke(withID: targetID)?.isText == true {
                    enterTextBoxEdit(for: targetID)
                } else {
                    selectSingleStroke(targetID)
                    if targetID == found.id || indexedStroke(withID: targetID)?.isImage == true {
                        performSelectionAction(.resize, feedback: false)
                    }
                }
                return
            }
            if let textHit = topText {
                select(.lasso)
                enterTextBoxEdit(for: textHit)
                return
            }
        }
        // 6. Editable geometric shape (including protruding shapes owned by an
        // unfolded note, #14) or Image tap in ANY tool.
        let outsideCandidates = nearbyStrokes(at: point, radiusInPoints: 12)
            .filter { isVisibleForOutsideTap($0) }
        if let hit = SelectionGeometry.hitEditableShape(point,
                strokes: outsideCandidates,
                radius: 12 / max(1, pageFrame.width)) {
            select(.lasso)
            selectSingleStroke(hit)
            return
        }
        if let imgHit = hitImageStroke(at: point, among: outsideCandidates) {
            select(.lasso)
            selectSingleStroke(imgHit)
            performSelectionAction(.resize, feedback: false)
            return
        }
        // V100 (#12): Tapping a table line with a finger in ANY tool selects that table alone in Resize mode.
        if let tableID = hitTableLine(at: location) {
            selectTable(tableID)
        }
    }

    @objc private func handleFingerCanvasLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard gesture.state == .began, activePencil == nil, scrubOriginal == nil,
              !fingerScrollView.isDragging, !fingerScrollView.isZooming,
              selectedIDs.isEmpty else { return }
        let location = gesture.location(in: self)
        guard containsPage(location) else { return }
        showPasteContext(at: location)
    }

    private func syncFingerScrollViewGeometry() {
        updateFingerScrollViewTouchPolicy()
        guard pageSize.width > 0, canvasRect.width > 0 else { return }
        guard lastFingerCanvasRect != canvasRect || lastFingerContentSize != pageSize ||
              fingerScrollContent.bounds.size != pageSize else { return }
        guard !syncingFingerScrollView else { return }
        // Reconfigure UIScrollView geometry only when canvasRect or pageSize
        // genuinely changes (launch, rotation, split view), never mid-gesture.
        syncingFingerScrollView = true
        let currentZoom = min(max(1, zoom), effectiveMaximumZoom)
        let pageSizeChanged = lastFingerContentSize != pageSize ||
            fingerScrollContent.bounds.size != pageSize
        fingerScrollView.frame = canvasRect
        fingerScrollView.minimumZoomScale = 1
        fingerScrollView.maximumZoomScale = effectiveMaximumZoom
        if pageSizeChanged {
            fingerScrollView.zoomScale = 1
            fingerScrollContent.transform = .identity
            fingerScrollContent.bounds = CGRect(origin: .zero, size: pageSize)
            fingerScrollContent.center = CGPoint(x: pageSize.width / 2,
                                                 y: pageSize.height / 2)
            fingerScrollContent.layer.shadowPath =
                UIBezierPath(rect: CGRect(origin: .zero, size: pageSize)).cgPath
            pencilKitProjection.setHostedPageSize(pageSize)
            lassoTransformClipContainer.frame = CGRect(origin: .zero, size: pageSize)
            fingerScrollView.contentSize = pageSize
            fingerScrollView.zoomScale = currentZoom
        }
        let insets = restingFingerScrollViewInsets(for: currentZoom)
        fingerScrollView.contentInset = insets
        let desiredOffset = CGPoint(
            x: pageSize.width * currentZoom / 2 - (canvasRect.width / 2 + pan.x),
            y: pageSize.height * currentZoom / 2 - (canvasRect.height / 2 + pan.y))
        fingerScrollView.contentOffset = clampedFingerOffset(desiredOffset, for: insets,
                                                             zoomScale: currentZoom)
        lastFingerCanvasRect = canvasRect
        lastFingerContentSize = pageSize
        syncingFingerScrollView = false
        if pageSizeChanged {
            adoptFingerScrollViewState(fingerScrollView,
                                       allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
        }
    }

    private func baseFingerScrollViewInsets() -> UIEdgeInsets {
        let x = max(0, (canvasRect.width - pageSize.width) / 2)
        let y = max(0, (canvasRect.height - pageSize.height) / 2)
        return UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    /// Extra edge travel granted smoothly as the user zooms in so page margins
    /// can be slid comfortably toward the middle of the screen to start new
    /// lines without writing right against the iPad bezel. At 100 % zoom the
    /// sheet remains centered with zero extra drift.
    private func edgeOverscrollInset(scaled: CGFloat, viewport: CGFloat,
                                     zoomScale: CGFloat, fraction: CGFloat) -> CGFloat {
        let centerInset = max(0, (viewport - scaled) / 2)
        guard zoomScale > 1.02 else { return centerInset }
        let progress = min(1, max(0, (zoomScale - 1.02) / 0.65))
        let smooth = progress * progress * (3 - 2 * progress)
        let comfortMargin = viewport * fraction * smooth
        return max(centerInset, comfortMargin)
    }

    private func zoomingFingerScrollViewInsets() -> UIEdgeInsets {
        let base = baseFingerScrollViewInsets()
        let x = max(base.left, canvasRect.width * 0.42)
        let y = max(base.top, canvasRect.height * 0.38)
        return UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func restingFingerScrollViewInsets(for zoomScale: CGFloat) -> UIEdgeInsets {
        let scaledWidth = pageSize.width * zoomScale
        let scaledHeight = pageSize.height * zoomScale
        let x = edgeOverscrollInset(scaled: scaledWidth, viewport: canvasRect.width,
                                    zoomScale: zoomScale, fraction: 0.42)
        let y = edgeOverscrollInset(scaled: scaledHeight, viewport: canvasRect.height,
                                    zoomScale: zoomScale, fraction: 0.38)
        // V89: Reserve keyboard height in bottom inset so Text editing can pan
        // the canvas upward without EVER zooming.
        return UIEdgeInsets(top: y, left: x, bottom: y + activeKeyboardHeight, right: x)
    }

    private func clampedFingerOffset(_ offset: CGPoint, for insets: UIEdgeInsets,
                                     zoomScale: CGFloat) -> CGPoint {
        let scaledWidth = pageSize.width * zoomScale
        let scaledHeight = pageSize.height * zoomScale
        let minX = -insets.left
        let maxX = max(minX, scaledWidth + insets.right - canvasRect.width)
        let minY = -insets.top
        let maxY = max(minY, scaledHeight + insets.bottom - canvasRect.height)
        return CGPoint(x: min(maxX, max(minX, offset.x)),
                       y: min(maxY, max(minY, offset.y)))
    }

    private func pruneInactiveFingerTouches() {
        fingers = fingers.filter { $0.key.phase != .ended && $0.key.phase != .cancelled }
        fingerDown = fingerDown.filter { $0.key.phase != .ended && $0.key.phase != .cancelled }
        if !fingerScrollView.isTracking && !fingerScrollView.isDragging &&
           !fingerScrollView.isZooming {
            fingers.removeAll()
            fingerDown.removeAll()
        }
    }

    private func settleFingerScrollViewInsets(animated: Bool) {
        guard pageSize.width > 0, canvasRect.width > 0 else { return }
        guard !fingerScrollView.isTracking, !fingerScrollView.isDragging,
              !fingerScrollView.isDecelerating, !fingerScrollView.isZooming,
              !fingerScrollView.isZoomBouncing else {
            needsFingerInsetSettle = true
            return
        }
        needsFingerInsetSettle = false
        let currentZoom = min(max(1, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let targetInsets = restingFingerScrollViewInsets(for: currentZoom)
        let currentOffset = fingerScrollView.contentOffset
        let targetOffset = clampedFingerOffset(currentOffset, for: targetInsets,
                                               zoomScale: currentZoom)
        let insetsChanged = fingerScrollView.contentInset != targetInsets
        let offsetNeedsSpring = hypot(targetOffset.x - currentOffset.x,
                                      targetOffset.y - currentOffset.y) > 0.5
        guard insetsChanged || offsetNeedsSpring else {
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            return
        }
        syncingFingerScrollView = true
        fingerScrollView.contentInset = targetInsets
        if animated && offsetNeedsSpring {
            fingerScrollView.contentOffset = currentOffset
            syncingFingerScrollView = false
            // V91 (#38): Keep selection restoration deferred until the 0.28s
            // bounce-back inset settle finishes so the selection never lags or detaches!
            settlingFingerScrollInsets = true
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.fingerScrollView.contentOffset = targetOffset
                self.adoptFingerScrollViewState(self.fingerScrollView,
                                                allowsHighResolutionRefresh: false)
            } completion: { [weak self] _ in
                guard let self else { return }
                self.settlingFingerScrollInsets = false
                self.adoptFingerScrollViewState(self.fingerScrollView,
                                                allowsHighResolutionRefresh: true)
                self.restoreSelectionAfterNavigationIfSettled()
            }
        } else {
            fingerScrollView.contentOffset = targetOffset
            syncingFingerScrollView = false
            settlingFingerScrollInsets = false
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            restoreSelectionAfterNavigationIfSettled()
        }
    }

    private func adoptFingerScrollViewState(_ scrollView: UIScrollView,
                                            allowsHighResolutionRefresh: Bool? = nil) {
        guard !syncingFingerScrollView, scrollView === fingerScrollView,
              pageSize.width > 0, canvasRect.width > 0,
              scrollView.zoomScale.isFinite,
              scrollView.contentOffset.x.isFinite,
              scrollView.contentOffset.y.isFinite else { return }
        let screenFrame = scrollView.convert(fingerScrollContent.frame, to: self)
        guard screenFrame.width > 0, screenFrame.height > 0,
              screenFrame.minX.isFinite, screenFrame.minY.isFinite else { return }
        syncingFingerScrollView = true
        zoom = max(0.25, screenFrame.width / pageSize.width)
        pan = CGPoint(x: screenFrame.midX - canvasRect.midX,
                      y: screenFrame.midY - canvasRect.midY)
        syncingFingerScrollView = false
        let refreshAllowed = allowsHighResolutionRefresh ?? canBakeInkTilesWhileIdle
        if pencilKitProjection.superview != nil {
            pencilKitProjection.setPageFrame(screenFrame, viewport: canvasRect,
                allowsHighResolutionRefresh: refreshAllowed)
            if !desiredLiveOverlayLayers().isEmpty {
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            }
        }
        updateLaserVisibleRegion()
        if hoverActive { updateHoverCursor(updateLaser: false) }
        if editingTextStrokeID != nil { layoutActiveTextEditor() }
        if !selectedIDs.isEmpty { updateSelectionOverlay() }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        fingerScrollContent
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === fingerScrollView else { return }
        fingerHoldTimer?.invalidate()
        fingerScrollDidMove = true
        if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard scrollView === fingerScrollView else { return }
        fingerHoldTimer?.invalidate()
        fingerScrollDidMove = true
        needsFingerInsetSettle = true
        if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
        let zoomInsets = zoomingFingerScrollViewInsets()
        if scrollView.contentInset != zoomInsets {
            let currentOffset = scrollView.contentOffset
            syncingFingerScrollView = true
            scrollView.contentInset = zoomInsets
            scrollView.contentOffset = currentOffset
            syncingFingerScrollView = false
        }
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if externalDropActive, scrollView === fingerScrollView, let locked = externalDropLockedOffset {
            if scrollView.contentOffset != locked {
                scrollView.setContentOffset(locked, animated: false)
            }
            return
        }
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === fingerScrollView else { return }
        if !decelerate {
            pruneInactiveFingerTouches()
            settleFingerScrollViewInsets(animated: true)
            restoreSelectionAfterNavigationIfSettled()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === fingerScrollView else { return }
        pruneInactiveFingerTouches()
        settleFingerScrollViewInsets(animated: true)
        restoreSelectionAfterNavigationIfSettled()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?,
                                 atScale scale: CGFloat) {
        guard scrollView === fingerScrollView else { return }
        needsFingerInsetSettle = true
        if !scrollView.isDragging && !scrollView.isDecelerating {
            pruneInactiveFingerTouches()
            settleFingerScrollViewInsets(animated: true)
            restoreSelectionAfterNavigationIfSettled()
        }
    }

    private func updatePencilKitSurfaceGeometry() {
        guard pencilKitProjection.superview != nil else { return }
        pencilKitProjection.setPageFrame(pageFrame, viewport: canvasRect,
            allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
        // The live overlay stays screen-resolved while its parent tracks the page.
        if legacyLiveStroke != nil { pencilKitProjection.invalidateLiveInk() }
        if editingTextStrokeID != nil { layoutActiveTextEditor() }
    }

    private var inkWidth: CGFloat {
        let options = penSettings.options(activePenFamily)
        let width = CGFloat(options.sizes[options.activeSize] / 148) * pageFrame.width
        // A tiny antialiasing floor instead of the old 0.7 pt clamp makes
        // 0.1 mm and 0.2 mm visibly different already during hover.
        return max(0.05, width)
    }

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
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.canvasDraw,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        pendingInkRect = .null
        let dark = traitCollection.userInterfaceStyle == .dark
        (dark ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
              : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)).setFill()
        ctx.fill(rect)
        guard pageSize.width > 0 else { return }
        // This view paints only the backdrop when fingerScrollView hosts the
        // white paper sheet. Committed ordinary ink is shown by PencilKit;
        // PencilKitProjectionView hosts the old vector renderer in a
        // screen-resolved semantic layer while the Pencil is down. Notes remain app-owned.
        guard fingerScrollView.superview == nil else { return }
        let frame = pageFrame
        let paperZone = frame.insetBy(dx: -28, dy: -28)
        if rect.intersects(paperZone) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 9), blur: 22,
                          color: UIColor.black.withAlphaComponent(dark ? 0.55 : 0.21).cgColor)
            UIColor.white.setFill()
            ctx.fill(frame)
            ctx.restoreGState()
        }
    }

    private func schedulePencilKitProjectionSync() {
        guard pencilKitProjection.superview != nil, !pencilKitProjectionSyncQueued else { return }
        pencilKitProjectionSyncQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pencilKitProjectionSyncQueued = false
            self.syncPencilKitProjection()
        }
    }

    private func resetLiveStrokeBacking(releaseBuffer: Bool = false) {
        liveFrozenStrokeID = nil
        liveFrozenSampleCount = 0
        if releaseBuffer {
            liveFrozenContext = nil
            liveFrozenScreenRect = .null
            liveFrozenScale = 1
        }
        liveFrozenPencilSoftenedForce = 0
        pencilKitProjection.clearAllFrozenLiveImages()
    }

    private func desiredLiveOverlayLayers() -> Set<Int> {
        var layers: Set<Int> = []
        if let live = legacyLiveStroke, !live.samples.isEmpty {
            layers.insert(inkLayer(for: live))
        }
        if let preview = formsPreviewStroke {
            layers.insert(inkLayer(for: preview))
        }
        for entry in pendingHandoffStrokes {
            layers.insert(entry.layer)
        }
        layers.formUnion(precisionEraserActiveLayers)
        for layer in precisionEraserHandoffPieces.keys {
            layers.insert(layer)
        }
        if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID) {
            layers.insert(inkLayer(for: stroke))
        }
        for editedID in lassoLiveEditedStrokeIDs {
            if let stroke = indexedStroke(withID: editedID) {
                layers.insert(inkLayer(for: stroke))
            }
        }
        if (lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil)) ||
            lassoLiveSelectionTransform {
            layers.insert(3)
        }
        return layers
    }

    private func syncActiveLiveOverlayLayers() {
        guard pencilKitProjection.superview != nil else { return }
        let layers = desiredLiveOverlayLayers()
        pencilKitProjection.setActiveLiveInkLayers(layers)
    }

    private func handleCommittedTilesSwapped() {
        if lassoTransformAwaitingSwap {
            clearLassoTransformPreview()
        }
        if precisionEraserAwaitingSwap {
            clearPrecisionEraserHandoff()
        }
        if !pendingHandoffStrokes.isEmpty {
            let committed = pencilKitProjectionRevision ?? pencilKitModelRevision
            pendingHandoffStrokes.removeAll { $0.revision <= committed }
        }
        if activePencil == nil {
            liveInkHandoffWork?.cancel()
            liveInkHandoffWork = nil
            liveInkHandoffGeneration &+= 1
            if legacyLiveStroke != nil {
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
            }
            pencilKitProjection.invalidateDecorations()
        }
        syncActiveLiveOverlayLayers()
        if !desiredLiveOverlayLayers().isEmpty {
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        }
    }

    private func syncLegacyLiveInk() {
        guard pencilKitProjection.superview != nil else { return }
        let isLiveDrawing = activePencil != nil && tool != .eraser && tool != .lasso &&
            preparedTool == nil
        guard isLiveDrawing, let live = page.strokes.last,
              !live.samples.isEmpty else {
            clearLegacyLiveInk(includeHandoff: false)
            return
        }
        let oldNeedsFill = legacyLiveStroke.map { $0.appearance.fillOpacity > 0 } ?? false
        let newStroke = legacyLiveStroke?.id != live.id
        liveInkHandoffWork?.cancel()
        liveInkHandoffWork = nil
        liveInkHandoffGeneration &+= 1
        legacyLiveStroke = live
        if newStroke || live.shape != nil || heldShape != nil || previewShape != nil {
            if liveFrozenStrokeID != nil && (newStroke || live.shape != nil || heldShape != nil || previewShape != nil) {
                resetLiveStrokeBacking()
            }
        }
        if newStroke {
            syncActiveLiveOverlayLayers()
        }
        // V88 (#3, #6): Only invalidate shape fills when fillOpacity > 0 —
        // NEVER re-render Sticky Notes or Images on every 120Hz Pencil sample!
        if oldNeedsFill || live.appearance.fillOpacity > 0 {
            pencilKitProjection.invalidateDecorations()
        }
    }

    private func canIncrementallyFreeze(_ stroke: InkStroke) -> Bool {
        // V88 (#3, #6): Also allow incremental freezing for strokes written
        // inside Sticky Notes so long handwriting on notes stays O(1) per sample!
        guard activePencil != nil,
              stroke.shape == nil, heldShape == nil, previewShape == nil,
              !stroke.isNote, !stroke.isImage, !stroke.isText,
              !stroke.isClosedFragment, !stroke.wasPrecisionClipped,
              stroke.appearance.pattern == .solid,
              stroke.appearance.fillOpacity == 0 else { return false }
        if stroke.tool == .pencil { return true }
        if stroke.tool == .fineliner {
            return stroke.appearance.kind == "ballpoint" ||
                stroke.appearance.kind == "brush" ||
                stroke.appearance.kind == "fountain"
        }
        return false
    }

    private func prepareLiveInkFrame() {
        guard pencilKitProjection.superview != nil else { return }
        advanceFrozenLiveStrokeIfEligible()
        updateLiveOverlayTipRectForCurrentState()
    }

    private func advanceFrozenLiveStrokeIfEligible() {
        guard let stroke = legacyLiveStroke, canIncrementallyFreeze(stroke) else {
            if liveFrozenSampleCount > 0 { resetLiveStrokeBacking() }
            return
        }
        let frame = pageFrame
        let visiblePaper = frame.intersection(canvasRect).integral
        guard !visiblePaper.isNull, visiblePaper.width >= 2, visiblePaper.height >= 2 else { return }
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        let geometryChanged = (liveFrozenScreenRect != visiblePaper ||
                               abs(liveFrozenScale - screenScale) > 0.01)
        if geometryChanged {
            resetLiveStrokeBacking(releaseBuffer: true)
        } else if liveFrozenStrokeID != stroke.id && liveFrozenSampleCount > 0 {
            resetLiveStrokeBacking(releaseBuffer: false)
        }
        let adjusted = effectiveStabilization(for: stroke)
        let radius = adjusted > 0 ? stabilizationRadius(for: adjusted) : 0
        let lockTail = adjusted > 0 ? (2 * radius + 10) : 12
        // V88 (#9): Keep short/medium strokes purely inside the 128pt quantized
        // tipView (avoiding full-screen bitmap snapshot latency on every letter);
        // start incremental freezing once a stroke grows beyond 72 samples.
        let minimumChunk = liveFrozenSampleCount == 0 ? 72 : 16
        guard stroke.samples.count >= liveFrozenSampleCount + lockTail + minimumChunk else { return }

        if liveFrozenContext == nil {
            let pixelWidth = Int(ceil(visiblePaper.width * screenScale))
            let pixelHeight = Int(ceil(visiblePaper.height * screenScale))
            guard pixelWidth > 0, pixelHeight > 0,
                  pixelWidth * pixelHeight <= 12_000_000 else { return }
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue |
                CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: bitmapInfo) else { return }
            // Convert CG bitmap origin to top-left UIKit coordinates in screen points.
            ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
            ctx.scaleBy(x: screenScale, y: -screenScale)
            ctx.translateBy(x: -visiblePaper.minX, y: -visiblePaper.minY)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            liveFrozenContext = ctx
            liveFrozenScreenRect = visiblePaper
            liveFrozenScale = screenScale
        }

        guard let ctx = liveFrozenContext else { return }
        if liveFrozenStrokeID != stroke.id {
            ctx.clear(visiblePaper)
            liveFrozenStrokeID = stroke.id
            liveFrozenSampleCount = 0
            if let firstSample = stroke.samples.first {
                liveFrozenPencilSoftenedForce = CGFloat(firstSample.force)
            }
        }
        let newFrozenEnd = stroke.samples.count - lockTail
        guard newFrozenEnd > liveFrozenSampleCount else { return }
        renderIncrementalStrokeRange(stroke, in: ctx, frame: frame,
                                     startIndex: liveFrozenSampleCount,
                                     endIndex: newFrozenEnd,
                                     softenedForce: &liveFrozenPencilSoftenedForce)
        liveFrozenSampleCount = newFrozenEnd
        if let frozenImage = ctx.makeImage() {
            pencilKitProjection.setFrozenLiveImage(frozenImage,
                                                   screenRect: visiblePaper,
                                                   scale: screenScale,
                                                   forLayer: inkLayer(for: stroke))
        }
    }

    /// Renders an incremental settled sample range `[startIndex, endIndex)` into
    /// either the persistent frozen bitmap or the active live tip context.
    private func renderIncrementalStrokeRange(_ stroke: InkStroke, in ctx: CGContext,
                                              frame: CGRect,
                                              startIndex: Int, endIndex: Int,
                                              softenedForce: inout CGFloat) {
        let count = stroke.samples.count
        guard count > 0, startIndex < endIndex, endIndex <= count else { return }
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        let width = inkWidth(for: stroke, frame: frame)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if stroke.tool == .pencil {
            let pixelScale = frame.width / max(1, pageSize.width)
            let densityScale = CGFloat(renderQuality.pencilGrainScale)
            for index in startIndex..<endIndex {
                let end = stroke.samples[index]
                let start = stroke.samples[max(0, index - 1)]
                let previous = CGPoint(x: frame.minX + CGFloat(start.x) * frame.width,
                                       y: frame.minY + CGFloat(start.y) * frame.height)
                let current = CGPoint(x: frame.minX + CGFloat(end.x) * frame.width,
                                      y: frame.minY + CGFloat(end.y) * frame.height)
                let dist = index == 0 ? CGFloat(0) : hypot(current.x - previous.x, current.y - previous.y)
                let endAlt = appearance.pencilTilt ? CGFloat(end.altitude) : (.pi / 2)
                let step = PencilGrain.stampStep(diameter: width, altitude: endAlt,
                                                 tiltEnabled: appearance.pencilTilt)
                let subdivisions = index == 0 ? 0 : min(8, max(1, Int(ceil(dist / step))))
                for part in (index == 0 ? 0 : 1)...subdivisions {
                    let fraction = index == 0 ? CGFloat(0) : CGFloat(part) / CGFloat(subdivisions)
                    let center = CGPoint(x: previous.x + (current.x - previous.x) * fraction,
                                         y: previous.y + (current.y - previous.y) * fraction)
                    let nx = CGFloat(start.x) + (CGFloat(end.x) - CGFloat(start.x)) * fraction
                    let ny = CGFloat(start.y) + (CGFloat(end.y) - CGFloat(start.y)) * fraction
                    let rawForce = CGFloat(start.force) + (CGFloat(end.force) - CGFloat(start.force)) * fraction
                    softenedForce += (rawForce - softenedForce) * 0.35
                    let altitude = CGFloat(start.altitude) +
                        (CGFloat(end.altitude) - CGFloat(start.altitude)) * fraction
                    let angleDelta = CGFloat(end.azimuth - start.azimuth)
                    let shortestTurn = atan2(sin(angleDelta), cos(angleDelta))
                    let azimuth = CGFloat(start.azimuth) + shortestTurn * fraction
                    _ = PencilGrain.draw(in: ctx, at: center, diameter: width,
                        altitude: appearance.pencilTilt ? altitude : .pi / 2,
                        azimuth: azimuth,
                        force: appearance.pencilPressure ? softenedForce : 0.65,
                        seed: PencilGrain.seed(x: nx, y: ny, sequence: index * 11 + part),
                        opacity: 1, previewQuality: false,
                        particleScale: pixelScale,
                        densityScale: densityScale,
                        pressureEnabled: appearance.pencilPressure,
                        tiltEnabled: appearance.pencilTilt,
                        pageFrame: frame)
                }
            }
            return
        }

        // Opaque fineliner families (ballpoint, brush, fountain): smooth only a
        // small local window around [startIndex, endIndex) and draw from
        // max(0, startIndex - 1) so the overlap join is completely seamless.
        let windowStart = max(0, startIndex - 10)
        let windowEnd = min(count, endIndex + 6)
        var rawPoints: [CGPoint] = []
        rawPoints.reserveCapacity(windowEnd - windowStart)
        for i in windowStart..<windowEnd {
            let s = stroke.samples[i]
            rawPoints.append(CGPoint(x: frame.minX + CGFloat(s.x) * frame.width,
                                     y: frame.minY + CGFloat(s.y) * frame.height))
        }
        let smoothed = smoothStroke(rawPoints)
        let drawFirstLocal = max(0, startIndex - 1) - windowStart
        let drawLastLocal = min(smoothed.count - 1, endIndex - 1 - windowStart)
        guard drawFirstLocal <= drawLastLocal else { return }

        if appearance.kind == "brush" {
            let windowSamples = Array(stroke.samples[windowStart..<windowEnd])
            let allWidths = BrushNib.strokeWidths(
                points: smoothed, samples: windowSamples, baseWidth: width,
                pageWidth: frame.width, sensitivity: appearance.pressure,
                initialForce: windowStart == 0 && smoothed.count > 1 ? brushHoverForce : nil)
            let subPoints = Array(smoothed[drawFirstLocal...drawLastLocal])
            let subWidths = Array(allWidths[drawFirstLocal...drawLastLocal])
            ctx.addPath(BrushNib.sweptPath(points: subPoints, widths: subWidths))
            ctx.fillPath()
        } else if appearance.kind == "fountain" {
            // V96 (#9): Use unified zoom-invariant FountainNib.resolvedForces so live,
            // frozen, and committed PencilKit rendering match identically with zero
            // start-of-stroke large-width flicker or speed-pressure jump on lift.
            let windowSamples = Array(stroke.samples[windowStart..<windowEnd])
            let forces = FountainNib.resolvedForces(
                samples: windowSamples,
                speedPressure: appearance.speedPressure)
            let rolls = windowSamples.map { -CGFloat($0.roll) }
            let subPoints = Array(smoothed[drawFirstLocal...drawLastLocal])
            let subForces = Array(forces[drawFirstLocal...drawLastLocal])
            let subRolls = Array(rolls[drawFirstLocal...drawLastLocal])
            // V87 (#14): Only taper true start (sample 0); keep trailing end untapered
            // during live stroke freezing so earlier chunks never pinch.
            let isTrueStart = (windowStart + drawFirstLocal) == 0
            let isTrueEnd = (windowStart + drawLastLocal) >= count - 1 && activePencil == nil
            ctx.addPath(FountainNib.sweptPath(points: subPoints, forces: subForces,
                rolls: subRolls, baseWidth: width, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation,
                taperStart: isTrueStart, taperEnd: isTrueEnd))
            ctx.fillPath()
        } else {
            // Ballpoint Catmull-Rom curve over the local slice with clamped tangents.
            var curvePoints: [CGPoint] = [smoothed[drawFirstLocal]]
            curvePoints.reserveCapacity(drawLastLocal - drawFirstLocal + 1)
            if drawLastLocal > drawFirstLocal {
                for idx in (drawFirstLocal + 1)..<drawLastLocal {
                    let pt = smoothed[idx]
                    if let prev = curvePoints.last, hypot(pt.x - prev.x, pt.y - prev.y) >= 0.15 {
                        curvePoints.append(pt)
                    }
                }
                let lastPt = smoothed[drawLastLocal]
                if let prev = curvePoints.last, hypot(lastPt.x - prev.x, lastPt.y - prev.y) >= 0.15 {
                    curvePoints.append(lastPt)
                } else if curvePoints.count > 1 {
                    curvePoints[curvePoints.count - 1] = lastPt
                }
            }
            if curvePoints.count == 1 {
                let dot = curvePoints[0]
                ctx.fillEllipse(in: CGRect(x: dot.x - width / 2, y: dot.y - width / 2,
                                           width: width, height: width))
            } else {
                ctx.beginPath()
                ctx.move(to: curvePoints[0])
                for i in 0..<(curvePoints.count - 1) {
                    let a = curvePoints[max(0, i - 1)], b = curvePoints[i]
                    let c = curvePoints[i + 1], d = curvePoints[min(curvePoints.count - 1, i + 2)]
                    let segX = c.x - b.x, segY = c.y - b.y
                    let segLength = hypot(segX, segY)
                    guard segLength > 0.0001 else { continue }
                    var t1x = (c.x - a.x) / 6, t1y = (c.y - a.y) / 6
                    var t2x = (d.x - b.x) / 6, t2y = (d.y - b.y) / 6
                    if (t1x * segX + t1y * segY) < 0 { t1x = segX / 3; t1y = segY / 3 }
                    if (t2x * segX + t2y * segY) < 0 { t2x = segX / 3; t2y = segY / 3 }
                    let maxHandle = segLength * 0.45
                    let len1 = hypot(t1x, t1y)
                    if len1 > maxHandle { let s = maxHandle / len1; t1x *= s; t1y *= s }
                    let len2 = hypot(t2x, t2y)
                    if len2 > maxHandle { let s = maxHandle / len2; t2x *= s; t2y *= s }
                    ctx.addCurve(to: c,
                                 control1: CGPoint(x: b.x + t1x, y: b.y + t1y),
                                 control2: CGPoint(x: c.x - t2x, y: c.y - t2y))
                }
                ctx.strokePath()
            }
        }
    }

    private func screenTipRect(for samples: ArraySlice<StrokeSample>,
                               stroke: InkStroke, frame: CGRect) -> CGRect {
        if stroke.isNote || stroke.isImage || stroke.isText || stroke.isTable {
            return SelectionGeometry.bounds(of: stroke, in: frame).insetBy(dx: -36, dy: -36)
        }
        guard let first = samples.first else { return .null }
        var minX = CGFloat(first.x), maxX = CGFloat(first.x)
        var minY = CGFloat(first.y), maxY = CGFloat(first.y)
        for sample in samples.dropFirst() {
            minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
            minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
        }
        let pad = max(40, inkPadding(for: stroke, frame: frame) * 2.5)
        return CGRect(
            x: frame.minX + minX * frame.width - pad,
            y: frame.minY + minY * frame.height - pad,
            width: (maxX - minX) * frame.width + 2 * pad,
            height: (maxY - minY) * frame.height + 2 * pad)
    }

    private func updateLiveOverlayTipRectForCurrentState() {
        guard pencilKitProjection.superview != nil else { return }
        let frame = pageFrame
        let visiblePaper = frame.intersection(canvasRect)
        guard !visiblePaper.isNull, !visiblePaper.isEmpty else { return }
        let layers = desiredLiveOverlayLayers()
        for layer in layers {
            var unionRect = CGRect.null
            if let preview = formsPreviewStroke, inkLayer(for: preview) == layer {
                let rect = screenTipRect(for: preview.samples[...], stroke: preview, frame: frame)
                if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
            }
            if let live = legacyLiveStroke, !live.samples.isEmpty, inkLayer(for: live) == layer {
                let tailStart = (liveFrozenStrokeID == live.id && liveFrozenSampleCount > 0)
                    ? max(0, liveFrozenSampleCount - 2) : 0
                let tailRect = screenTipRect(for: live.samples[tailStart...], stroke: live, frame: frame)
                if !tailRect.isNull { unionRect = unionRect.isNull ? tailRect : unionRect.union(tailRect) }
                if !predictedGhostSamples.isEmpty {
                    let predRect = screenTipRect(for: predictedGhostSamples[...], stroke: live, frame: frame)
                    if !predRect.isNull { unionRect = unionRect.isNull ? predRect : unionRect.union(predRect) }
                }
                if live.tool == .drawShape, let shape = previewShape {
                    var preview = live
                    preview.setShape(shape)
                    let shapeRect = screenTipRect(for: preview.samples[...], stroke: preview, frame: frame)
                    if !shapeRect.isNull { unionRect = unionRect.isNull ? shapeRect : unionRect.union(shapeRect) }
                }
            }
            for entry in pendingHandoffStrokes where entry.layer == layer {
                let rect = screenTipRect(for: entry.stroke.samples[...], stroke: entry.stroke, frame: frame)
                if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
            }
            if activePencil != nil && tool == .eraser && !precisionEraserHiddenIDs.isEmpty {
                for (index, pieces) in eraserWorkingStrokes
                    where page.strokes.indices.contains(index) {
                    let orig = page.strokes[index]
                    let targetLayer = orig.noteParent != nil ? 3 : inkLayer(for: orig)
                    guard targetLayer == layer else { continue }
                    for piece in pieces {
                        let rect = screenTipRect(for: piece.samples[...], stroke: piece, frame: frame)
                        if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
                    }
                }
            }
            if let handoffPieces = precisionEraserHandoffPieces[layer] {
                for piece in handoffPieces {
                    let rect = screenTipRect(for: piece.samples[...], stroke: piece, frame: frame)
                    if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
                }
            }
            if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID),
               inkLayer(for: stroke) == layer {
                let rect = screenTipRect(for: stroke.samples[...], stroke: stroke, frame: frame)
                if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
            }
            for editedID in lassoLiveEditedStrokeIDs {
                if let stroke = indexedStroke(withID: editedID), inkLayer(for: stroke) == layer {
                    let rect = screenTipRect(for: stroke.samples[...], stroke: stroke, frame: frame)
                    if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
                }
            }
            if layer == 3 && ((lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil)) ||
                              lassoLiveSelectionTransform) {
                unionRect = visiblePaper
            }
            let clamped = unionRect.isNull ? .zero : unionRect.intersection(visiblePaper).integral
            pencilKitProjection.updateLiveTipRect(clamped, forLayer: layer)
        }
    }

    private func scheduleLegacyLiveInkHandoff(for strokeID: UUID,
                                              after delay: TimeInterval? = nil,
                                              until deadline: TimeInterval? = nil) {
        let isTracked = legacyLiveStroke?.id == strokeID ||
            pendingHandoffStrokes.contains(where: { $0.stroke.id == strokeID })
        guard isTracked else { return }
        liveInkHandoffWork?.cancel()
        liveInkHandoffGeneration &+= 1
        let generation = liveInkHandoffGeneration
        let retryDeadline = deadline ?? CACurrentMediaTime() + 0.65
        let handoffDelay = delay ?? (1.0 / 60.0)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.liveInkHandoffGeneration == generation else { return }
            if CACurrentMediaTime() < retryDeadline &&
                !self.pencilKitProjection.hasCurrentHighResolutionTilesForViewport() {
                self.scheduleLegacyLiveInkHandoff(for: strokeID,
                                                  after: 1.0 / 60.0,
                                                  until: retryDeadline)
                return
            }
            self.liveInkHandoffWork = nil
            self.pendingHandoffStrokes.removeAll { $0.stroke.id == strokeID }
            if self.legacyLiveStroke?.id == strokeID && self.activePencil == nil {
                self.legacyLiveStroke = nil
                self.resetLiveStrokeBacking()
            }
            self.syncActiveLiveOverlayLayers()
            self.pencilKitProjection.invalidateDecorations()
        }
        liveInkHandoffWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + handoffDelay, execute: work)
    }

    private func clearLegacyLiveInk(includeHandoff: Bool = true) {
        liveInkHandoffWork?.cancel()
        liveInkHandoffWork = nil
        liveInkHandoffGeneration &+= 1
        let hadLive = legacyLiveStroke != nil || liveFrozenSampleCount > 0 ||
            (includeHandoff && !pendingHandoffStrokes.isEmpty)
        legacyLiveStroke = nil
        resetLiveStrokeBacking()
        if includeHandoff {
            pendingHandoffStrokes.removeAll(keepingCapacity: true)
        }
        guard hadLive else { return }
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateDecorations()
    }

    private func drawLiveInk(in context: CGContext, dirty: CGRect, layer: Int? = nil) {
        _ = dirty
        let frame = pageFrame
        guard !frame.isNull, !frame.isEmpty else { return }
        context.saveGState()
        context.clip(to: frame)

        // 1. Pending handoff strokes waiting for async background tile bake swap.
        for entry in pendingHandoffStrokes where layer == nil || entry.layer == layer {
            renderInk(entry.stroke, in: context, frame: frame, preview: false,
                      stage: .liveCanvas)
        }

        // 2. V92 Unified Hide-Once Eraser (Precision, Standard, & Stroke; Paper & Sticky Notes):
        // live remaining cut pieces rendered on alpha-transparent Retina overlays at 120 FPS!
        if activePencil != nil && tool == .eraser && !precisionEraserHiddenIDs.isEmpty {
            for (index, pieces) in eraserWorkingStrokes
                where page.strokes.indices.contains(index) {
                let orig = page.strokes[index]
                let targetLayer = orig.noteParent != nil ? 3 : inkLayer(for: orig)
                guard layer == nil || targetLayer == layer else { continue }
                for piece in pieces {
                    renderInk(piece, in: context, frame: frame, preview: false,
                              stage: .eraserPreview)
                }
            }
        }
        if let handoffLayer = layer, let handoffPieces = precisionEraserHandoffPieces[handoffLayer] {
            for piece in handoffPieces {
                renderInk(piece, in: context, frame: frame, preview: false,
                          stage: .eraserPreview)
            }
        }

        // 3. Lasso direct-shape vertex editing, live thickness slider preview, live handle resize, or note-transfer clip preview.
        if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID),
           layer == nil || inkLayer(for: stroke) == layer {
            renderInk(stroke, in: context, frame: frame, preview: false,
                      stage: .selection)
        }
        if !lassoLiveEditedStrokeIDs.isEmpty {
            for stroke in page.strokes where lassoLiveEditedStrokeIDs.contains(stroke.id) &&
                (layer == nil || inkLayer(for: stroke) == layer) {
                renderInk(stroke, in: context, frame: frame, preview: false,
                          stage: .selection)
            }
        }
        if layer == 3 && lassoLiveSelectionTransform {
            // Render all transformed strokes (Sticky Notes + their children, Text Boxes, Images, Ink)
            // in exact `page.strokes` order so handle resizing stays 100% crisp at 120 FPS!
            for idx in transformPreviewIndices where page.strokes.indices.contains(idx) {
                let stroke = page.strokes[idx]
                if stroke.noteParent != nil && transformPreviewIDs.contains(stroke.noteParent!) {
                    continue // Drawn immediately after its parent Sticky Note below.
                }
                renderInk(stroke, in: context, frame: frame, preview: false, stage: .selection)
                if stroke.isNote && !stroke.noteCollapsed {
                    for childIdx in transformPreviewIndices where page.strokes.indices.contains(childIdx) {
                        let child = page.strokes[childIdx]
                        if child.noteParent == stroke.id && child.tool == .highlighter {
                            renderInk(child, in: context, frame: frame, preview: false, stage: .selection)
                        }
                    }
                    for childIdx in transformPreviewIndices where page.strokes.indices.contains(childIdx) {
                        let child = page.strokes[childIdx]
                        if child.noteParent == stroke.id && child.tool != .highlighter {
                            renderInk(child, in: context, frame: frame, preview: false, stage: .selection)
                        }
                    }
                }
            }
        } else if layer == 3 && lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil) {
            for stroke in selectedStrokes {
                renderInk(stroke, in: context, frame: frame, preview: false,
                          stage: .selection)
            }
        }

        // 4. Active stroke under the Apple Pencil (incremental frozen tail + seamless full-opacity prediction).
        if let preview = formsPreviewStroke, layer == nil || inkLayer(for: preview) == layer {
            renderInk(preview, in: context, frame: frame, preview: false,
                      opacity: 1.0, stage: .liveCanvas)
        }
        if let stroke = legacyLiveStroke, layer == nil || inkLayer(for: stroke) == layer {
            if activePencil != nil, stroke.tool == .drawShape {
                // V88 (#14): Draw Shape shows raw live ink + prediction at 25%
                // opacity, and recognized preview shape at 50% opacity.
                renderInk(stroke, in: context, frame: frame, preview: false,
                          opacity: 0.25, stage: .liveCanvas)
                if let ghost = predictedGhostInk {
                    renderInk(ghost, in: context, frame: frame, preview: false,
                              opacity: 0.25, stage: .predictedGhost)
                }
                if let shape = previewShape {
                    var preview = stroke
                    preview.setShape(shape)
                    renderInk(preview, in: context, frame: frame, preview: false,
                              opacity: 0.50, stage: .liveCanvas)
                }
            } else if activePencil != nil,
                      stroke.tool == .highlighter,
                      stroke.shape == nil,
                      !predictedGhostSamples.isEmpty {
                // Combine real + predicted highlighter samples inside ONE transparency
                // layer so there is zero overlap seam and seamless full opacity to the tip.
                var combined = stroke
                combined.samples.append(contentsOf: predictedGhostSamples)
                renderInk(combined, in: context, frame: frame, preview: false,
                          opacity: 1, stage: .liveCanvas)
            } else if liveFrozenStrokeID == stroke.id && liveFrozenSampleCount > 0 &&
                      liveFrozenSampleCount < stroke.samples.count {
                // Prefix [0, liveFrozenSampleCount) is already painted in frozenLayer.
                // Paint ONLY the active tail + predicted tip in O(1) time.
                var tailStroke = stroke
                if activePencil != nil && !predictedGhostSamples.isEmpty && stroke.shape == nil {
                    tailStroke.samples.append(contentsOf: predictedGhostSamples)
                }
                var tailForce = liveFrozenPencilSoftenedForce
                renderIncrementalStrokeRange(tailStroke, in: context, frame: frame,
                                             startIndex: liveFrozenSampleCount,
                                             endIndex: tailStroke.samples.count,
                                             softenedForce: &tailForce)
            } else {
                renderInk(stroke, in: context, frame: frame, preview: false,
                          stage: .liveCanvas)
                if activePencil != nil, let ghost = predictedGhostInk {
                    renderInk(ghost, in: context, frame: frame, preview: false,
                              opacity: 1, stage: .predictedGhost)
                }
            }
        }
        context.restoreGState()
    }

    private func syncPencilKitProjection(forceCommitted: Bool = false,
                                         preserveLiveDuringCommit: Bool = true) {
        guard pencilKitProjection.superview != nil else { return }
        let isLiveDrawing = activePencil != nil && tool != .eraser && tool != .lasso &&
            preparedTool == nil
        if isLiveDrawing {
            // Pencil contact is painted by the legacy vector renderer above
            // the page. PencilKit receives the immutable stroke only after lift.
            syncLegacyLiveInk()
            return
        }
        if let live = legacyLiveStroke,
           !page.strokes.contains(where: { $0.id == live.id && $0 == live }) {
            // Do not let a stale lift overlay resurrect an undone or edited ink.
            clearLegacyLiveInk(includeHandoff: false)
        }
        if !pendingHandoffStrokes.isEmpty {
            let validIDs = Set(page.strokes.map(\.id))
            pendingHandoffStrokes.removeAll { !validIDs.contains($0.stroke.id) }
        }
        if forceCommitted && lassoTransformAwaitingSwap {
            clearLassoTransformPreview()
        }
        if forceCommitted && precisionEraserAwaitingSwap {
            clearPrecisionEraserHandoff()
        }
        if forceCommitted || pencilKitProjectionRevision != pencilKitModelRevision {
            let allowRefresh = canBakeInkTilesWhileIdle || (forceCommitted && tool != .eraser)
            pencilKitProjection.setCommitted(displayedPencilKitStrokes(),
                revision: pencilKitModelRevision, force: forceCommitted,
                allowsHighResolutionRefresh: allowRefresh)
            pencilKitProjectionRevision = pencilKitModelRevision
            if !isLiveDrawing { inkLayerCount = page.strokes.count }
        }
        if preserveLiveDuringCommit {
            if let strokeID = legacyLiveStroke?.id {
                scheduleLegacyLiveInkHandoff(for: strokeID)
            } else if let latestHandoff = pendingHandoffStrokes.last {
                scheduleLegacyLiveInkHandoff(for: latestHandoff.stroke.id)
            }
        } else {
            clearLegacyLiveInk(includeHandoff: true)
        }
        syncActiveLiveOverlayLayers()
    }

    private func displayedPencilKitStrokes() -> [InkStroke] {
        guard activePencil != nil, tool == .eraser, !eraserWorkingStrokes.isEmpty else {
            return page.strokes
        }
        var displayed = page.strokes
        for (index, pieces) in eraserWorkingStrokes.sorted(by: { $0.key > $1.key })
            where displayed.indices.contains(index) {
            displayed.replaceSubrange(index...index, with: pieces)
        }
        return displayed
    }

    private func pencilKitOverlayStrokes() -> [InkStroke] {
        var strokes = displayedPencilKitStrokes()
        guard let live = legacyLiveStroke else { return strokes }
        if let index = strokes.firstIndex(where: { $0.id == live.id }) {
            strokes[index] = live
        } else {
            strokes.append(live)
        }
        return strokes
    }

    /// Shape fills are decorations rather than strokes, so keep their existing
    /// Core Graphics fill while PencilKit owns the visible editable outline.
    private func drawPencilKitShapeFills(in context: CGContext, dirty: CGRect) {
        let frame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        context.saveGState()
        context.clip(to: dirty)
        let liveID = legacyLiveStroke?.id
        let hiddenTransformIDs: Set<UUID> = (lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil)
            ? transformPreviewIDs : []
        for stroke in pencilKitOverlayStrokes() where !stroke.isNote &&
            stroke.appearance.fillOpacity > 0 &&
            stroke.id != liveID &&
            !hiddenTransformIDs.contains(stroke.id) &&
            !precisionEraserHiddenIDs.contains(stroke.id) {
            let points: [CGPoint]
            if stroke.isClosedFragment {
                points = stroke.samples.map(\.point)
            } else if let shape = stroke.shape {
                switch shape.kind {
                case .circle, .ellipse, .rectangle:
                    points = shape.points()
                case .polyline:
                    let vertices = shape.points()
                    guard let first = vertices.first, let last = vertices.last,
                          hypot((first.x - last.x) * pageFrame.width,
                                (first.y - last.y) * pageFrame.height) < 12 else { continue }
                    points = vertices
                case .line, .curve, .dynamicCurve, .dynamicElbow:
                    continue
                }
            } else {
                continue
            }
            guard points.count >= 3 else { continue }
            context.saveGState()
            if let parentID = stroke.noteParent {
                // Hide children of folded notes, but allow unfolded note
                // children to extend outside the note border without clipping.
                guard let index = strokeIndex[parentID], page.strokes.indices.contains(index),
                      page.strokes[index].id == parentID, page.strokes[index].isNote,
                      !page.strokes[index].noteCollapsed else {
                    context.restoreGState()
                    continue
                }
            }
            context.beginPath()
            context.move(to: CGPoint(x: points[0].x * frame.width,
                                     y: points[0].y * frame.height))
            for point in points.dropFirst() {
                context.addLine(to: CGPoint(x: point.x * frame.width,
                                            y: point.y * frame.height))
            }
            context.closePath()
            let opacity = min(1, max(0, CGFloat(stroke.appearance.fillOpacity)))
            context.setFillColor(PenPalette.color(stroke.appearance.color)
                .withAlphaComponent(opacity).cgColor)
            context.fillPath()
            context.restoreGState()
        }
        context.restoreGState()
    }

    /// Paper-level images positioned BEFORE any normal paper ink stroke render
    /// in the underlay object layer (below PencilKit ink so you can highlight
    /// and write right on top of inserted photos). Paper images positioned
    /// AFTER all normal paper ink (e.g. newly inserted or brought "Nach vorne")
    /// render in the foreground object layer below Sticky Notes.
    private func lastPaperInkStrokeIndex() -> Int? {
        for index in page.strokes.indices.reversed() {
            let s = page.strokes[index]
            if !s.isNote && !s.isImage && !s.isText && s.noteParent == nil &&
               !s.samples.isEmpty && s.tool != .eraser && s.tool != .lasso {
                return index
            }
        }
        return nil
    }

    /// V92 Unified Layer 1: Only Locked Background Images live in the underlay layer (-1).
    /// Unlocked images, Sticky Notes (+ children), Text Boxes, Pen, Shapes, Pencil, and Tape
    /// share ONE unified Layer 1 array-order group (above Layer 0 Highlighter).
    private func underlayPaperImageCount() -> Int {
        page.strokes.reduce(0) { $0 + (($1.isImage && $1.isLocked) ? 1 : 0) }
    }

    private func hasUnderlayPaperImages() -> Bool {
        underlayPaperImageCount() > 0
    }

    private func currentHiddenProjectionStrokeIDs() -> Set<UUID> {
        var ids = precisionEraserHiddenIDs
        if lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform {
            ids.formUnion(transformPreviewIDs)
        }
        ids.formUnion(lassoLiveEditedStrokeIDs)
        if let editID = editingTextStrokeID {
            ids.insert(editID)
        }
        return ids
    }

    private func syncProjectionHiddenStrokeIDs(dirtyRects: [CGRect]? = nil,
                                               allowsHighResolutionRefresh: Bool = true) {
        guard pencilKitProjection.superview != nil else { return }
        pencilKitProjection.setHiddenStrokeIDs(currentHiddenProjectionStrokeIDs(),
                                               dirtyRects: dirtyRects,
                                               allowsHighResolutionRefresh: allowsHighResolutionRefresh)
    }

    private func snapshotTextBoxForLayer1(_ stroke: InkStroke, scale: CGFloat)
        -> (image: CGImage, referenceRect: CGRect)? {
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        let rawBounds = SelectionGeometry.bounds(of: stroke, in: refFrame).insetBy(dx: -24, dy: -24)
        let targetRect = rawBounds.intersection(refFrame.insetBy(dx: -24, dy: -24))
        guard !targetRect.isNull, targetRect.width >= 1, targetRect.height >= 1 else { return nil }
        let maxDim = max(targetRect.width, targetRect.height)
        let safeScale = max(1, min(scale, min(8, 2048 / maxDim)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.opaque = false
        fmt.scale = safeScale
        let uiImage = UIGraphicsImageRenderer(size: targetRect.size, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: -targetRect.minX, y: -targetRect.minY)
            TextBoxGeometry.draw(stroke, in: ctx, frame: refFrame)
        }
        guard let cg = uiImage.cgImage else { return nil }
        return (cg, targetRect)
    }

    private func snapshotStickyNoteGroupForLayer1(_ note: InkStroke, children: [InkStroke],
                                                  scale: CGFloat)
        -> (image: CGImage, referenceRect: CGRect)? {
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        var unionRect = SelectionGeometry.bounds(of: note, in: refFrame).insetBy(dx: -28, dy: -28)
        for child in children {
            let cb = SelectionGeometry.bounds(of: child, in: refFrame).insetBy(dx: -24, dy: -24)
            if !cb.isNull && !cb.isEmpty { unionRect = unionRect.union(cb) }
        }
        let targetRect = unionRect.intersection(refFrame.insetBy(dx: -32, dy: -32))
        guard !targetRect.isNull, targetRect.width >= 1, targetRect.height >= 1 else { return nil }
        let maxDim = max(targetRect.width, targetRect.height)
        let safeScale = max(1, min(scale, min(8, 2048 / maxDim)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.opaque = false
        fmt.scale = safeScale
        let uiImage = UIGraphicsImageRenderer(size: targetRect.size, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: -targetRect.minX, y: -targetRect.minY)
            renderInk(note, in: ctx, frame: refFrame, preview: false, stage: .liveCanvas)
            if !note.noteCollapsed {
                for child in children where child.tool == .highlighter {
                    renderInk(child, in: ctx, frame: refFrame, preview: false, stage: .liveCanvas)
                }
                for child in children where child.tool != .highlighter {
                    renderInk(child, in: ctx, frame: refFrame, preview: false, stage: .liveCanvas)
                }
            }
        }
        guard let cg = uiImage.cgImage else { return nil }
        return (cg, targetRect)
    }

    private func drawPencilKitUnderlayObjects(in context: CGContext, dirty: CGRect) {
        let referenceFrame = CGRect(origin: .zero,
                                    size: PencilKitProjectionView.referenceSize)
        context.saveGState()
        context.clip(to: dirty)
        let source = pencilKitOverlayStrokes()
        // Locked background images ONLY render beneath Layer 0 Highlighter & Unified Layer 1.
        for stroke in source where stroke.isImage && stroke.isLocked {
            let b = SelectionGeometry.bounds(of: stroke, in: referenceFrame).insetBy(dx: -24, dy: -24)
            guard b.intersects(dirty) else { continue }
            renderInk(stroke, in: context, frame: referenceFrame, preview: false,
                      stage: .liveCanvas)
        }
        context.restoreGState()
    }

    private func drawPencilKitObjects(in context: CGContext, dirty: CGRect) {
        let referenceFrame = CGRect(origin: .zero,
                                    size: PencilKitProjectionView.referenceSize)
        context.saveGState()
        context.clip(to: dirty)
        let liveID = legacyLiveStroke?.id
        let hiddenIDs = currentHiddenProjectionStrokeIDs()
        let source = pencilKitOverlayStrokes()
        var childrenByNote: [UUID: [InkStroke]] = [:]
        for s in source where s.noteParent != nil {
            if let p = s.noteParent, s.id != liveID, !hiddenIDs.contains(s.id) {
                childrenByNote[p, default: []].append(s)
            }
        }
        // Fallback pre-tile draw in EXACT unified `page.strokes` array order.
        for stroke in source {
            guard stroke.noteParent == nil,
                  !(stroke.isImage && stroke.isLocked),
                  stroke.id != liveID,
                  !hiddenIDs.contains(stroke.id) else { continue }
            if stroke.isNote {
                let b = SelectionGeometry.bounds(of: stroke, in: referenceFrame).insetBy(dx: -28, dy: -28)
                if b.intersects(dirty) {
                    renderInk(stroke, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
                }
                if !stroke.noteCollapsed, let kids = childrenByNote[stroke.id] {
                    for c in kids where c.tool == .highlighter {
                        let cb = SelectionGeometry.bounds(of: c, in: referenceFrame).insetBy(dx: -24, dy: -24)
                        if cb.intersects(dirty) {
                            renderInk(c, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
                        }
                    }
                    for c in kids where c.tool != .highlighter {
                        let cb = SelectionGeometry.bounds(of: c, in: referenceFrame).insetBy(dx: -24, dy: -24)
                        if cb.intersects(dirty) {
                            renderInk(c, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
                        }
                    }
                }
            } else if stroke.isImage || stroke.isText {
                let b = SelectionGeometry.bounds(of: stroke, in: referenceFrame).insetBy(dx: -24, dy: -24)
                guard b.intersects(dirty) else { continue }
                renderInk(stroke, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
            }
        }
        context.restoreGState()
    }

    private var inkReferenceFrame: CGRect {
        CGRect(x: 0, y: 0, width: spatialReferenceWidth,
               height: spatialReferenceWidth * InkGeometry.pageAspect)
    }

    private func inkTileRect(for key: InkTileKey) -> CGRect {
        let x = CGFloat(key.x) * inkTileSize
        let y = CGFloat(key.y) * inkTileSize
        guard x < inkReferenceFrame.maxX, y < inkReferenceFrame.maxY else { return .null }
        return CGRect(x: x, y: y,
                      width: min(inkTileSize, inkReferenceFrame.maxX - x),
                      height: min(inkTileSize, inkReferenceFrame.maxY - y))
    }

    // A small overlap keeps antialiasing and thick nib edges seamless. Each
    // tile is still clipped to its core rectangle when it is composited.
    private func inkTileContentRect(for key: InkTileKey) -> CGRect {
        inkTileRect(for: key).insetBy(dx: -inkTileBleed, dy: -inkTileBleed)
    }

    private func referenceRect(for screenRect: CGRect, frame: CGRect) -> CGRect {
        guard frame.width > 0, frame.height > 0 else { return .null }
        let scaleX = spatialReferenceWidth / frame.width
        let scaleY = inkReferenceFrame.height / frame.height
        return CGRect(x: (screenRect.minX - frame.minX) * scaleX,
                      y: (screenRect.minY - frame.minY) * scaleY,
                      width: screenRect.width * scaleX,
                      height: screenRect.height * scaleY)
    }

    private func normalizedInkRect(_ referenceRect: CGRect) -> CGRect {
        guard !referenceRect.isNull, !referenceRect.isEmpty else { return .null }
        return CGRect(x: referenceRect.minX / inkReferenceFrame.width,
                      y: referenceRect.minY / inkReferenceFrame.height,
                      width: referenceRect.width / inkReferenceFrame.width,
                      height: referenceRect.height / inkReferenceFrame.height)
    }

    private func inkTileKeys(intersecting rect: CGRect) -> [InkTileKey] {
        let clipped = rect.intersection(inkReferenceFrame)
        guard !clipped.isNull, !clipped.isEmpty else { return [] }
        let minimumX = max(0, Int(floor(clipped.minX / inkTileSize)))
        let minimumY = max(0, Int(floor(clipped.minY / inkTileSize)))
        let maximumX = max(minimumX, Int(floor((clipped.maxX - 0.001) / inkTileSize)))
        let maximumY = max(minimumY, Int(floor((clipped.maxY - 0.001) / inkTileSize)))
        var result: [InkTileKey] = []
        for y in minimumY...maximumY {
            for x in minimumX...maximumX { result.append(InkTileKey(x: x, y: y)) }
        }
        return result
    }

    private func inkViewportReferenceRects(frame: CGRect) -> (visible: CGRect, cache: CGRect) {
        let visibleScreenRect = canvasRect.intersection(frame)
        guard !visibleScreenRect.isNull, !visibleScreenRect.isEmpty else {
            return (.null, .null)
        }
        let visible = referenceRect(for: visibleScreenRect, frame: frame)
        let cache = visible.insetBy(dx: -inkTileViewportMargin,
                                    dy: -inkTileViewportMargin)
            .intersection(inkReferenceFrame)
        return (visible, cache)
    }

    private func cachedInkStrokes(intersecting normalizedRect: CGRect,
                                  prefixCount: Int) -> [InkStroke] {
        let candidates = strokes(intersecting: normalizedRect)
        var identifiers = Set(candidates.map(\.id))
        for stroke in candidates {
            if let parent = stroke.noteParent { identifiers.insert(parent) }
        }
        var indices = Set<Int>()
        for id in identifiers {
            for index in strokeIndicesByID[id] ?? [] where index < prefixCount {
                indices.insert(index)
            }
        }
        let source = transformTouch != nil ? transformBefore : page.strokes
        return indices.sorted().compactMap { index in
            guard source.indices.contains(index), page.strokes.indices.contains(index),
                  source[index].id == page.strokes[index].id else {
                return nil
            }
            return source[index]
        }
    }

    private func inkTileEstimatedBytes(_ contentRect: CGRect, scale: CGFloat,
                                       layers: [CGLayer?]) -> Int {
        let count = layers.reduce(0) { $0 + ($1 == nil ? 0 : 1) }
        guard count > 0 else { return 0 }
        let pixels = contentRect.width * contentRect.height * scale * scale
        return Int(pixels * CGFloat(count) * 4)
    }

    private func storeInkTile(_ tile: InkTile, for key: InkTileKey) {
        let previous = inkTiles[key]?.estimatedBytes ?? 0
        inkTileCacheBytes = max(0, inkTileCacheBytes - previous + tile.estimatedBytes)
        inkTiles[key] = tile
    }

    private func removeInkTile(_ key: InkTileKey) {
        guard let removed = inkTiles.removeValue(forKey: key) else { return }
        inkTileCacheBytes = max(0, inkTileCacheBytes - removed.estimatedBytes)
    }

    private func inkTileScale(frame: CGRect, keys: [InkTileKey]) -> CGFloat {
        let displayScale = window?.screen.scale ?? UIScreen.main.scale
        let pixelsPerReferencePoint = displayScale * frame.width / spatialReferenceWidth
        let maximumScale = inkTileRasterLimit / (inkTileSize + 2 * inkTileBleed)
        let allocatedArea = keys.reduce(CGFloat(0)) { area, key in
            let content = inkTileContentRect(for: key)
            return area + content.width * content.height
        }
        // Reserve four RGBA surfaces per logical tile. The budget is tied to
        // the currently retained rectangle, not a whole-page zoom multiplier.
        let bytesAtUnitScale = Double(allocatedArea * 4 * 4)
        let memoryScale = sqrt(Double(inkTileMemoryLimit) / max(1, bytesAtUnitScale))
        let baseScale = min(maximumScale,
                            max(1, min(pixelsPerReferencePoint, CGFloat(memoryScale))))
        return max(0.5, baseScale * CGFloat(renderQuality.tileResolutionScale))
    }

    private func makeInkTile(_ key: InkTileKey, scale: CGFloat,
                             strokeCount: Int) -> InkTile? {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var built = false
        var candidateCount = 0
        var renderedLayerCounts = [0, 0, 0, 0]
        defer {
            if diagnosticStart > 0 {
                let elapsed = (CACurrentMediaTime() - diagnosticStart) * 1000
                performanceDiagnostics.record(.tileRaster, milliseconds: elapsed)
                performanceDiagnostics.recordTileRaster(x: key.x, y: key.y, scale: scale,
                    candidates: candidateCount, layerCounts: renderedLayerCounts,
                    succeeded: built, milliseconds: elapsed)
                performanceDiagnostics.increment(built ? .tileBuilds : .tileBuildFailures)
            }
        }
        let coreRect = inkTileRect(for: key)
        guard !coreRect.isNull, !coreRect.isEmpty else { return nil }
        let contentRect = inkTileContentRect(for: key)
        let queryRect = contentRect.insetBy(dx: -inkTileCandidateMargin,
                                            dy: -inkTileCandidateMargin)
        let candidates = cachedInkStrokes(intersecting: normalizedInkRect(queryRect),
                                          prefixCount: strokeCount)
        candidateCount = candidates.count
        performanceDiagnostics.increment(.tileCandidateStrokes, by: candidates.count)
        var tile = InkTile()
        tile.scale = scale
        tile.strokeCount = strokeCount
        tile.renderQuality = renderQuality
        inkTileAccessClock &+= 1
        tile.lastUse = inkTileAccessClock
        for layerIndex in 0...3 {
            let relevant = candidates.filter {
                inkLayer(for: $0) == layerIndex &&
                    dirtyRect(for: $0, frame: inkReferenceFrame).intersects(contentRect)
            }
            renderedLayerCounts[layerIndex] = relevant.count
            guard !relevant.isEmpty else { continue }
            guard let layer = makeInkLayer(size: contentRect.size, scale: scale),
                  let bitmap = layer.context else { return nil }
            bitmap.saveGState()
            bitmap.translateBy(x: -contentRect.minX, y: -contentRect.minY)
            bitmap.clip(to: contentRect)
            prepareInkContext(bitmap)
            for stroke in orderedLayerStrokes(relevant, layer: layerIndex) {
                renderInk(stroke, in: bitmap, frame: inkReferenceFrame, preview: false,
                          cachedBase: true, stage: .tileRaster)
            }
            bitmap.restoreGState()
            tile.layers[layerIndex] = layer
        }
        tile.estimatedBytes = inkTileEstimatedBytes(contentRect, scale: scale,
                                                    layers: tile.layers)
        built = true
        return tile
    }

    /// Retain recently visited page tiles across pans and zooms. Only evict
    /// offscreen tiles when the explicit cache budget is exceeded; otherwise a
    /// small back-and-forth gesture repeatedly destroys and rerasterizes ink.
    private func trimInkTiles(visibleRect: CGRect) {
        while inkTileCacheBytes > inkTileMemoryLimit {
            let candidates = inkTiles.keys.filter {
                !visibleRect.intersects(inkTileRect(for: $0))
            }
            guard let oldest = candidates.min(by: {
                (inkTiles[$0]?.lastUse ?? 0) < (inkTiles[$1]?.lastUse ?? 0)
            }) else { return }
            performanceDiagnostics.increment(.tileEvictions)
            removeInkTile(oldest)
        }
    }

    private var canBakeInkTilesWhileIdle: Bool {
        window != nil && activePencil == nil && transformTouch == nil && fingers.isEmpty &&
            spring == nil && !recognizerPinching && !draggingFloating && !diagnosticPanelVisible &&
            !fingerScrollView.isTracking && !fingerScrollView.isDragging &&
            !fingerScrollView.isDecelerating && !fingerScrollView.isZooming &&
            !fingerScrollView.isZoomBouncing
    }

    private func hasPendingInkTileResolutionUpgrade(frame: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0, inkLayerCount >= 0,
              inkLayerCount <= page.strokes.count else { return false }
        let regions = inkViewportReferenceRects(frame: frame)
        guard !regions.cache.isNull, !regions.cache.isEmpty else { return false }
        let keys = inkTileKeys(intersecting: regions.cache)
        let targetScale = inkTileScale(frame: frame, keys: keys)
        return keys.contains { key in
            guard let tile = inkTiles[key] else { return false }
            if tile.strokeCount != inkLayerCount || tile.renderQuality != renderQuality {
                return true
            }
            return targetScale > tile.scale * 1.08
        }
    }

    private func scheduleInkTileBakeIfNeeded(frame: CGRect) {
        guard canBakeInkTilesWhileIdle,
              hasPendingInkTileResolutionUpgrade(frame: frame) else {
            cancelInkTileBake()
            return
        }
        guard inkTileBakeLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(bakeNextInkTile(_:)))
        link.preferredFramesPerSecond = 30
        link.add(to: .main, forMode: .common)
        inkTileBakeLink = link
    }

    @objc private func bakeNextInkTile(_ link: CADisplayLink) {
        guard link === inkTileBakeLink, canBakeInkTilesWhileIdle,
              hasPendingInkTileResolutionUpgrade(frame: pageFrame) else {
            cancelInkTileBake()
            return
        }
        // The normal draw path upgrades one existing tile OR rasterizes one
        // offscreen prefetch tile on this frame. Spreading that optional work
        // across idle frames avoids bursts after a Pencil lift or viewport move.
        setNeedsDisplay(bounds)
    }

    private func cancelInkTileBake() {
        inkTileBakeLink?.invalidate()
        inkTileBakeLink = nil
    }

    @discardableResult
    private func ensureViewportInkTiles(frame: CGRect,
                                        allowResolutionUpgrade: Bool = true) -> Bool {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.viewportCache,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        if !allowResolutionUpgrade { cancelInkTileBake() }
        guard frame.width > 0, frame.height > 0 else { return false }
        if inkLayerCount < 0 {
            rebuildStrokeIndex()
            inkLayerCount = page.strokes.count
        }
        guard inkLayerCount <= page.strokes.count else { return false }
        if inkCacheBasePageWidth <= 0 { inkCacheBasePageWidth = pageSize.width }
        let regions = inkViewportReferenceRects(frame: frame)
        guard !regions.cache.isNull, !regions.cache.isEmpty else {
            // The page may be temporarily outside the viewport during rubber-band
            // navigation. Keep its tiles in the bounded LRU cache for the return.
            cancelInkTileBake()
            inkCacheViewportRect = .null
            return true
        }

        let allKeys = inkTileKeys(intersecting: regions.cache)
        let visibleKeys = Set(inkTileKeys(intersecting: regions.visible))
        // Prioritize visible repairs/upgrades before optional margin prefetch.
        let keys = allKeys.sorted {
            let leftVisible = visibleKeys.contains($0)
            let rightVisible = visibleKeys.contains($1)
            if leftVisible != rightVisible { return leftVisible }
            return $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y
        }
        // Do not discard tiles merely because they left the current prefetch
        // rectangle. `trimInkTiles` enforces the memory cap using LRU instead.
        inkCacheViewportRect = regions.cache
        let targetScale = inkTileScale(frame: frame, keys: keys)
        let transientScale = min(targetScale, inkTileInteractiveRasterScaleLimit)
        var sharpenedOneTile = false
        for key in keys {
            if let current = inkTiles[key] {
                let mustRefresh = current.strokeCount != inkLayerCount
                let qualityOutdated = current.renderQuality != renderQuality
                let refreshQualityThisFrame = allowResolutionUpgrade && qualityOutdated &&
                    !sharpenedOneTile
                let shouldSharpen = allowResolutionUpgrade &&
                    targetScale > current.scale * 1.08
                let maySharpenThisFrame = shouldSharpen && !sharpenedOneTile
                var tile = current
                inkTileAccessClock &+= 1
                tile.lastUse = inkTileAccessClock
                if mustRefresh || refreshQualityThisFrame || maySharpenThisFrame {
                    let updatedScale: CGFloat
                    if refreshQualityThisFrame {
                        updatedScale = targetScale
                    } else if maySharpenThisFrame {
                        updatedScale = max(current.scale, targetScale)
                    } else if mustRefresh && !allowResolutionUpgrade {
                        updatedScale = min(current.scale, transientScale)
                    } else {
                        updatedScale = current.scale
                    }
                    guard let updated = makeInkTile(key, scale: updatedScale,
                                                    strokeCount: inkLayerCount) else { return false }
                    tile = updated
                    if refreshQualityThisFrame {
                        sharpenedOneTile = true
                        performanceDiagnostics.increment(.tileQualityRefreshes)
                    } else if maySharpenThisFrame {
                        sharpenedOneTile = true
                        performanceDiagnostics.increment(.tileResolutionUpgrades)
                    }
                }
                storeInkTile(tile, for: key)
            } else {
                let visible = visibleKeys.contains(key)
                // The 128-point margin is prefetch, not visible content. Avoid
                // rasterizing new offscreen tiles in a live gesture; while idle,
                // fill at most one missing margin tile per display frame.
                if !visible && (!allowResolutionUpgrade || sharpenedOneTile) { continue }
                let buildScale = (allowResolutionUpgrade && !visible) ? targetScale : transientScale
                guard let tile = makeInkTile(key, scale: buildScale,
                                              strokeCount: inkLayerCount) else { return false }
                storeInkTile(tile, for: key)
                sharpenedOneTile = true
            }
        }
        trimInkTiles(visibleRect: regions.visible)
        if allowResolutionUpgrade { scheduleInkTileBakeIfNeeded(frame: frame) }
        return true
    }

    private func drawInkTiles(in ctx: CGContext, frame: CGRect,
                              clippedTo clipRect: CGRect,
                              layerIndex requestedLayer: Int? = nil) {
        let visibleClip = frame.intersection(clipRect)
        guard !visibleClip.isNull, !visibleClip.isEmpty else { return }
        let referenceClip = referenceRect(for: visibleClip, frame: frame)
        let keys = inkTiles.keys.filter { inkTileRect(for: $0).intersects(referenceClip) }
            .sorted { $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y }
        let scaleX = frame.width / spatialReferenceWidth
        let scaleY = frame.height / inkReferenceFrame.height
        ctx.saveGState()
        ctx.clip(to: visibleClip)
        ctx.interpolationQuality = .high
        for key in keys {
            guard let tile = inkTiles[key] else { continue }
            let coreRect = inkTileRect(for: key)
            let contentRect = inkTileContentRect(for: key)
            let coreScreenRect = CGRect(
                x: frame.minX + coreRect.minX * scaleX,
                y: frame.minY + coreRect.minY * scaleY,
                width: coreRect.width * scaleX,
                height: coreRect.height * scaleY)
            let contentScreenOrigin = CGPoint(
                x: frame.minX + contentRect.minX * scaleX,
                y: frame.minY + contentRect.minY * scaleY)
            for layerIndex in (requestedLayer.map { [$0] } ?? [0, 1, 2, 3]) {
                guard tile.layers.indices.contains(layerIndex),
                      let layer = tile.layers[layerIndex] else { continue }
                ctx.saveGState()
                ctx.clip(to: coreScreenRect)
                ctx.translateBy(x: contentScreenOrigin.x, y: contentScreenOrigin.y)
                ctx.scaleBy(x: scaleX, y: scaleY)
                ctx.draw(layer, at: .zero)
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
    }

    private func drawCachedInk(in ctx: CGContext, frame: CGRect, dirty: CGRect) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.inkDraw,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        // Live eraser redraws only indexed strokes within its dirty sweep. The
        // retained tiles are untouched until the collected edits are committed.
        if activePencil != nil && tool == .eraser {
            drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                    limitedTo: dirty, diagnosticStage: .eraserPreview)
            return
        }
        if inkLayerCount < 0 || inkLayerCount > page.strokes.count { rebuildInkLayers() }
        let canSharpen = canBakeInkTilesWhileIdle
        guard ensureViewportInkTiles(frame: frame, allowResolutionUpgrade: canSharpen) else {
            // Allocation failure remains visually correct and local: use the
            // spatial index for this dirty rectangle, never replay the page.
            performanceDiagnostics.increment(.vectorFallbackDraws)
            drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                    limitedTo: dirty, diagnosticFallback: true,
                    diagnosticStage: .vectorFallback)
            return
        }
        if transformTouch != nil {
            guard transformBackdropReady else {
                drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                        limitedTo: dirty, diagnosticStage: .selection)
                return
            }
            drawSelectionTransform(in: ctx, frame: frame, dirty: dirty)
            return
        }

        let writing = activePencil != nil && tool != .lasso
        let tailStart = min(max(0, inkLayerCount), page.strokes.count)
        ctx.saveGState()
        ctx.clip(to: frame.intersection(dirty))
        // Each retained tile has independent marker/ink/tape/note surfaces.
        // Composite one entire layer at a time so live ink obeys the same
        // stable stacking order as the cached page while Pencil is drawing.
        for layerIndex in 0...3 {
            drawInkTiles(in: ctx, frame: frame, clippedTo: dirty,
                         layerIndex: layerIndex)
            if tailStart < page.strokes.count {
                for index in tailStart..<page.strokes.count {
                    let current = page.strokes[index]
                    guard inkLayer(for: current) == layerIndex else { continue }
                    if writing, index == page.strokes.count - 1,
                       tool == .drawShape {
                        renderInk(current, in: ctx, frame: frame, preview: false,
                                  opacity: 0.25, stage: .liveCanvas)
                        if let shape = previewShape {
                            var preview = current
                            preview.setShape(shape)
                            renderInk(preview, in: ctx, frame: frame, preview: false,
                                      opacity: 0.50, stage: .liveCanvas)
                        }
                    } else {
                        renderInk(current, in: ctx, frame: frame, preview: false,
                                  stage: .liveCanvas)
                    }
                }
            }
            if writing, let ghost = predictedGhostInk,
               inkLayer(for: ghost) == layerIndex {
                drawPredictedGhost(in: ctx, frame: frame)
            }
        }
        ctx.restoreGState()
    }

    private func drawSelectionTransform(in ctx: CGContext, frame: CGRect, dirty: CGRect) {
        let clipRect = frame.intersection(dirty)
        guard !clipRect.isNull, !clipRect.isEmpty else { return }
        let sourceRect = transformBackdropRect.offsetBy(dx: frame.minX, dy: frame.minY)
        let sourceClip = sourceRect.intersection(clipRect)

        // Existing tiles stay frozen outside the source footprint. Only the
        // backdrop beneath the selection and the selected strokes are live.
        ctx.saveGState()
        let outside = CGMutablePath()
        outside.addRect(clipRect)
        if !sourceClip.isNull && !sourceClip.isEmpty { outside.addRect(sourceClip) }
        ctx.addPath(outside)
        ctx.clip(using: .evenOdd)
        drawInkTiles(in: ctx, frame: frame, clippedTo: clipRect)
        if inkLayerCount < page.strokes.count {
            for layerIndex in 0...3 {
                let tail = (inkLayerCount..<page.strokes.count).filter {
                    inkLayer(for: page.strokes[$0]) == layerIndex
                }.map { page.strokes[$0] }
                for stroke in orderedLayerStrokes(tail, layer: layerIndex) {
                    if !transformPreviewIDs.contains(stroke.id) {
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: .selection)
                    }
                }
            }
        }
        ctx.restoreGState()

        if !sourceClip.isNull && !sourceClip.isEmpty {
            ctx.saveGState()
            ctx.clip(to: sourceClip)
            UIColor.white.setFill()
            ctx.fill(sourceRect)
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.clip(to: clipRect)
        for layerIndex in 0...3 {
            if !sourceClip.isNull && !sourceClip.isEmpty,
               let backdrop = transformBackdropLayers[layerIndex] {
                ctx.saveGState()
                ctx.clip(to: sourceClip)
                ctx.draw(backdrop, at: sourceRect.origin)
                ctx.restoreGState()
            }
            if layerIndex == 3 && dropTargetNoteID == nil && dragSourceNoteID != nil {
                for stroke in selectedStrokes where stroke.noteParent != nil {
                    renderInk(stroke, in: ctx, frame: frame, preview: false,
                              stage: .selection)
                }
            }
            let layerIndices = transformPreviewIndicesByLayer[layerIndex].filter {
                page.strokes.indices.contains($0)
            }
            let strokes = layerIndices.map { page.strokes[$0] }
            for stroke in orderedLayerStrokes(strokes, layer: layerIndex) {
                if selectedIDs.contains(stroke.id) &&
                   (stroke.noteParent != nil || dropTargetNoteID != nil &&
                    StickyNoteGeometry.canAttach(stroke)) { continue }
                renderInk(stroke, in: ctx, frame: frame, preview: false,
                          stage: .selection)
            }
        }
        for stroke in selectedStrokes where
            (stroke.noteParent != nil && dragSourceNoteID == nil) ||
            (dropTargetNoteID != nil && StickyNoteGeometry.canAttach(stroke)) {
            renderInk(stroke, in: ctx, frame: frame, preview: false,
                      stage: .selection)
        }
        ctx.restoreGState()
    }

    /// A small UIKit renderer supplies the same scale/color-space context used
    /// by UIGraphicsImageRenderer; each CGLayer owns one bounded tile surface.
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

    /// Invalidates stale tile contents and immediately prepares only the
    /// visible rectangle plus its generous thick-nib prefetch margin.
    private func rebuildInkLayers() {
        if pencilKitProjection.superview != nil {
            rebuildStrokeIndex()
            invalidateInkLayers()
            inkLayerCount = page.strokes.count
            syncPencilKitProjection(forceCommitted: true)
            invalidateInk(bounds)
            return
        }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.fullCacheRebuild,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
                performanceDiagnostics.increment(.fullInkCacheRebuilds)
            }
        }
        rebuildStrokeIndex()
        invalidateInkLayers()
        inkLayerCount = page.strokes.count
        guard pageFrame.width > 0, pageFrame.height > 0 else { return }
        _ = ensureViewportInkTiles(frame: pageFrame, allowResolutionUpgrade: false)
        invalidateInk(bounds)
    }

    // Temporary lasso backdrops use a local renderer. Page ink itself uses
    // adaptive viewport tiles, capped independently at 1024px per tile.
    private func cacheScale(for size: CGSize) -> CGFloat {
        let displayScale = window?.screen.scale ?? 2
        let maxDimension = max(size.width, size.height)
        guard maxDimension > 0 else { return displayScale }
        return min(displayScale, 4096 / maxDimension)
    }

    private func rebuildInkLayersIfNeeded(includeStrokeCount: Bool = true) {
        if pencilKitProjection.superview != nil {
            if includeStrokeCount && inkLayerCount != page.strokes.count {
                rebuildStrokeIndex()
                inkLayerCount = page.strokes.count
                syncPencilKitProjection(forceCommitted: true)
            }
            return
        }
        if includeStrokeCount && inkLayerCount != page.strokes.count {
            rebuildInkLayers()
            return
        }
        _ = ensureViewportInkTiles(frame: pageFrame,
                                   allowResolutionUpgrade: canBakeInkTilesWhileIdle)
    }

    /// Paints a newly committed stroke directly into intersecting cached layers.
    /// Unlike a regional clear-and-replay, this preserves all older pixels and
    /// renders the new stroke only once per affected tile. Note-owned ink can be
    /// inserted before later notes, so that layer keeps the canonical repair.
    private func appendStrokeToInkTiles(_ stroke: InkStroke, dirty: CGRect,
                                        previousStrokeCount: Int) -> Bool {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var repaired = false
        var touchedTiles = 0
        var renderedStrokes = 0
        defer {
            if diagnosticStart > 0 {
                let elapsed = (CACurrentMediaTime() - diagnosticStart) * 1000
                performanceDiagnostics.record(.regionalRepair, milliseconds: elapsed)
                performanceDiagnostics.recordRegionalRepair(width: dirty.isNull ? 0 : dirty.width,
                    height: dirty.isNull ? 0 : dirty.height, candidates: 1,
                    tiles: touchedTiles, renderedStrokes: renderedStrokes,
                    succeeded: repaired, milliseconds: elapsed)
                performanceDiagnostics.increment(repaired ? .regionalRepairSuccesses : .regionalRepairFailures)
            }
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0,
              inkLayerCount == previousStrokeCount,
              page.strokes.count == previousStrokeCount + 1,
              page.strokes.last?.id == stroke.id,
              !dirty.isNull, !dirty.isEmpty,
              inkTiles.values.allSatisfy({ $0.strokeCount == previousStrokeCount }) else {
            return false
        }

        let referenceScale = CGSize(width: spatialReferenceWidth / frame.width,
                                    height: inkReferenceFrame.height / frame.height)
        let pageRegion = CGRect(x: dirty.minX * referenceScale.width,
                                y: dirty.minY * referenceScale.height,
                                width: dirty.width * referenceScale.width,
                                height: dirty.height * referenceScale.height)
        let clippedPageRegion = pageRegion.intersection(inkReferenceFrame)
        if clippedPageRegion.isNull || clippedPageRegion.isEmpty {
            inkLayerCount = page.strokes.count
            for key in Array(inkTiles.keys) {
                guard var tile = inkTiles[key] else { continue }
                tile.strokeCount = page.strokes.count
                storeInkTile(tile, for: key)
            }
            invalidateInk(dirty.offsetBy(dx: frame.minX, dy: frame.minY))
            repaired = true
            return true
        }

        let layerIndex = inkLayer(for: stroke)
        let intersectingKeys = Array(inkTiles.keys).filter {
            inkTileContentRect(for: $0).intersects(clippedPageRegion)
        }
        guard intersectingKeys.allSatisfy({
            inkTiles[$0]?.renderQuality == renderQuality
        }) else { return false }

        let referenceFrame = inkReferenceFrame
        for key in intersectingKeys {
            guard var tile = inkTiles[key], tile.strokeCount == previousStrokeCount else {
                return false
            }
            let contentRect = inkTileContentRect(for: key)
            let layer: CGLayer
            if let existing = tile.layers[layerIndex] {
                layer = existing
            } else if let created = makeInkLayer(size: contentRect.size, scale: tile.scale) {
                layer = created
            } else {
                return false
            }
            guard let bitmap = layer.context else { return false }
            bitmap.saveGState()
            bitmap.translateBy(x: -contentRect.minX, y: -contentRect.minY)
            bitmap.clip(to: contentRect)
            prepareInkContext(bitmap)
            renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false,
                      cachedBase: true, stage: .regionalRepair)
            bitmap.restoreGState()
            tile.layers[layerIndex] = layer
            tile.strokeCount = page.strokes.count
            tile.estimatedBytes = inkTileEstimatedBytes(contentRect, scale: tile.scale,
                                                        layers: tile.layers)
            storeInkTile(tile, for: key)
            touchedTiles += 1
            renderedStrokes += 1
        }

        inkLayerCount = page.strokes.count
        // Cached tiles not intersecting the new stroke keep their existing
        // pixels; only advance their model prefix so later appends stay safe.
        for key in Array(inkTiles.keys) {
            guard var tile = inkTiles[key], tile.strokeCount != page.strokes.count else { continue }
            guard tile.strokeCount == previousStrokeCount else { return false }
            tile.strokeCount = page.strokes.count
            storeInkTile(tile, for: key)
        }
        trimInkTiles(visibleRect: inkViewportReferenceRects(frame: frame).visible)
        invalidateInk(dirty.offsetBy(dx: frame.minX, dy: frame.minY))
        repaired = true
        if touchedTiles > 0 {
            performanceDiagnostics.increment(.incrementalTileStrokeAppends)
        }
        return true
    }

    /// Commits a completed stroke to the visible PencilKit projection. The
    /// retained tile-cache implementation remains the projection-free fallback.
    private func commitStrokeToCache(_ stroke: InkStroke?) {
        if pencilKitProjection.superview != nil {
            // On a fresh empty page inkLayerCount starts at -1; treat that as 0
            // so Stroke #1 takes the crisp incremental append + handoff path
            // instead of flashing the unmasked low-res PKCanvasView.
            let previousCount = max(0, inkLayerCount)
            let referenceFrame = CGRect(origin: .zero,
                                        size: PencilKitProjectionView.referenceSize)
            var changedRect = stroke.map { dirtyRect(for: $0, frame: referenceFrame) }
            if let pid = stroke?.noteParent, let parentNote = indexedStroke(withID: pid) {
                let noteRect = dirtyRect(for: parentNote, frame: referenceFrame)
                changedRect = changedRect.map { $0.union(noteRect) } ?? noteRect
            }
            // V93: Under Unified Layer 1, unlocked Sticky Note child strokes bake
            // asynchronously on `tileBakeQueue`, so keep them on Layer 3 via
            // `pendingHandoffStrokes` until `onCommittedTilesSwapped` (zero lift flash!).
            // Only structural object placements (new Note, Image, Text Box, or locked)
            // bypass handoff.
            let isImmediateStructuralObject = stroke.map {
                $0.isNote || $0.isImage || $0.isText || $0.isLocked || $0.tool == .tape
            } ?? false
            if isImmediateStructuralObject {
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
            }
            if let stroke, previousCount == page.strokes.count - 1,
               pencilKitProjection.appendCommitted(stroke,
                   previousSourceCount: previousCount, revision: pencilKitModelRevision,
                   dirtyRect: changedRect,
                   allowsHighResolutionRefresh: true) {
                inkLayerCount = page.strokes.count
                pencilKitProjectionRevision = pencilKitModelRevision
                if isImmediateStructuralObject {
                    syncActiveLiveOverlayLayers()
                    updateLiveOverlayTipRectForCurrentState()
                    pencilKitProjection.invalidateLiveInk()
                    return
                }
                // Move lifted stroke (including unlocked Sticky Note strokes!) into
                // the handoff queue so Layer 3 bridges the exact 1-2 frame async bake.
                pendingHandoffStrokes.append((stroke: stroke,
                                              layer: inkLayer(for: stroke),
                                              revision: pencilKitModelRevision))
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
                scheduleLegacyLiveInkHandoff(for: stroke.id)
                return
            }
            inkLayerCount = page.strokes.count
            if let stroke, !isImmediateStructuralObject {
                pendingHandoffStrokes.append((stroke: stroke,
                                              layer: inkLayer(for: stroke),
                                              revision: pencilKitModelRevision))
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
            }
            syncPencilKitProjection(forceCommitted: true,
                                    preserveLiveDuringCommit: stroke != nil && !isImmediateStructuralObject)
            if let stroke {
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
                if !isImmediateStructuralObject {
                    scheduleLegacyLiveInkHandoff(for: stroke.id)
                }
            }
            return
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else {
            invalidateInkLayers()
            invalidateInk(bounds)
            return
        }
        if let stroke, let last = page.strokes.last,
           last.id == stroke.id, inkLayerCount >= 0,
           inkLayerCount == page.strokes.count - 1 {
            let dirty = dirtyRect(for: stroke,
                                  frame: CGRect(origin: .zero, size: frame.size))
            let layer = inkLayer(for: stroke)
            let appendKeepsStackingOrder = layer != 3 ||
                (stroke.isNote && stroke.noteParent == nil)
            if appendKeepsStackingOrder,
               appendStrokeToInkTiles(stroke, dirty: dirty,
                                      previousStrokeCount: inkLayerCount) { return }
            if rebakeInkRegion(dirty, previousStrokeCount: inkLayerCount) { return }
        }

        // Structural or unbounded edits invalidate tile surfaces, not the page.
        rebuildStrokeIndex()
        invalidateInkLayers()
        inkLayerCount = page.strokes.count
        _ = ensureViewportInkTiles(frame: frame, allowResolutionUpgrade: false)
        invalidateInk(bounds)
    }

    private func orderedLayerStrokes(_ strokes: [InkStroke], layer: Int) -> [InkStroke] {
        guard layer == 3 else { return strokes }
        var result: [InkStroke] = []
        var noteIDs = Set<UUID>()
        for note in strokes where note.isNote {
            noteIDs.insert(note.id)
            result.append(note)
            // V91 (#39): Inside a Sticky Note, paint ink/images first, then Text Boxes above them.
            result.append(contentsOf: strokes.filter { $0.noteParent == note.id && !$0.isText })
            result.append(contentsOf: strokes.filter { $0.noteParent == note.id && $0.isText })
        }
        // V91 (#3): Include note-owned items even when their parent note is NOT
        // in `strokes` (e.g. Lasso GPU transform snapshot while dragging items inside a Sticky Note!).
        result.append(contentsOf: strokes.filter {
            if let pid = $0.noteParent, !noteIDs.contains(pid) { return !$0.isText }
            return false
        })
        result.append(contentsOf: strokes.filter {
            if let pid = $0.noteParent, !noteIDs.contains(pid) { return $0.isText }
            return false
        })
        // V89: Standalone page Text Boxes render on the VERY HIGHEST layer above Sticky Notes.
        result.append(contentsOf: strokes.filter { $0.isText && $0.noteParent == nil })
        return result
    }

    /// The same order as orderedLayerStrokes, but on stroke indices: a note is
    /// painted before the ink/text that belongs to it, orphan note children are
    /// preserved for transform snapshots (V91 #3), and standalone Text Boxes paint highest.
    private func orderedLayerIndices(_ indices: [Int], layer: Int) -> [Int] {
        guard layer == 3 else { return indices }
        var result: [Int] = []
        var noteIDs = Set<UUID>()
        for index in indices where page.strokes.indices.contains(index) &&
            page.strokes[index].isNote {
            let parentID = page.strokes[index].id
            noteIDs.insert(parentID)
            result.append(index)
            result.append(contentsOf: indices.filter {
                page.strokes.indices.contains($0) &&
                page.strokes[$0].noteParent == parentID &&
                !page.strokes[$0].isText
            })
            result.append(contentsOf: indices.filter {
                page.strokes.indices.contains($0) &&
                page.strokes[$0].noteParent == parentID &&
                page.strokes[$0].isText
            })
        }
        result.append(contentsOf: indices.filter {
            guard page.strokes.indices.contains($0),
                  let pid = page.strokes[$0].noteParent,
                  !noteIDs.contains(pid) else { return false }
            return !page.strokes[$0].isText
        })
        result.append(contentsOf: indices.filter {
            guard page.strokes.indices.contains($0),
                  let pid = page.strokes[$0].noteParent,
                  !noteIDs.contains(pid) else { return false }
            return page.strokes[$0].isText
        })
        result.append(contentsOf: indices.filter {
            page.strokes.indices.contains($0) &&
            page.strokes[$0].isText &&
            page.strokes[$0].noteParent == nil
        })
        return result
    }

    private func inkLayer(for stroke: InkStroke) -> Int {
        if stroke.isNote || stroke.noteParent != nil || stroke.isText { return 3 }
        if stroke.tool == .highlighter { return 0 }
        return 1
    }

    private func rebuildStrokeIndex() {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.fullStrokeIndexRebuilds)
                performanceDiagnostics.record(.fullIndexRebuild,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        strokeIndex.removeAll(keepingCapacity: true)
        strokeIndex.reserveCapacity(page.strokes.count)
        strokeIndicesByID.removeAll(keepingCapacity: true)
        strokeIndicesByID.reserveCapacity(page.strokes.count)
        strokeIndicesByNoteParent.removeAll(keepingCapacity: true)
        noteIndices.removeAll(keepingCapacity: true)
        noteIndices.reserveCapacity(page.strokes.count / 16)
        tableIndices.removeAll(keepingCapacity: true)
        strokeBoundsCache.removeAll(keepingCapacity: true)
        strokeBoundsCache.reserveCapacity(page.strokes.count)
        spatialGrid.removeAll(keepingCapacity: true)
        for i in 0..<4 { layerBuckets[i].removeAll(keepingCapacity: true) }
        for (index, stroke) in page.strokes.enumerated() {
            indexStroke(stroke, at: index)
        }
    }

    /// Add one finalized appended stroke without scanning every prior sample.
    /// Structural edits still take the full, canonical rebuild path.
    @discardableResult
    private func appendStrokeToIndex(_ stroke: InkStroke, at index: Int) -> Bool {
        guard index == page.strokes.count - 1, index >= 0,
              page.strokes[index].id == stroke.id,
              strokeIndicesByID[stroke.id] == nil else { return false }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        indexStroke(stroke, at: index)
        if diagnosticStart > 0 {
            performanceDiagnostics.increment(.incrementalStrokeIndexUpdates)
            performanceDiagnostics.record(.incrementalIndex,
                milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
        }
        return true
    }

    private func indexStroke(_ stroke: InkStroke, at index: Int) {
        if strokeIndex[stroke.id] == nil { strokeIndex[stroke.id] = index }
        strokeIndicesByID[stroke.id, default: []].append(index)
        if stroke.isNote { noteIndices.append(index) }
        if stroke.isTable { tableIndices.append(index) }
        if let parent = stroke.noteParent {
            strokeIndicesByNoteParent[parent, default: []].append(index)
        }
        let layer = min(3, max(0, inkLayer(for: stroke)))
        layerBuckets[layer].append(index)

        var bounds = CGRect.null
        if stroke.isTable, let td = stroke.tableData {
            let padX = max(0.008, CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / 148.0)
            let padY = padX / InkGeometry.pageAspect
            bounds = td.bounds.insetBy(dx: -padX, dy: -padY)
        } else if stroke.isImage {
            let corners = ImageGeometry.corners(of: stroke)
            if let first = corners.first {
                var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
                for p in corners.dropFirst() {
                    minX = min(minX, p.x); maxX = max(maxX, p.x)
                    minY = min(minY, p.y); maxY = max(maxY, p.y)
                }
                bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
        } else if let first = stroke.samples.first {
            var minX = CGFloat(first.x), maxX = CGFloat(first.x)
            var minY = CGFloat(first.y), maxY = CGFloat(first.y)
            for sample in stroke.samples.dropFirst() {
                minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
                minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
            }
            let padX = SelectionGeometry.paintedHalfWidth(for: stroke)
            let padY = padX / InkGeometry.pageAspect
            bounds = CGRect(x: minX - padX, y: minY - padY,
                            width: (maxX - minX) + padX * 2,
                            height: (maxY - minY) + padY * 2)
        }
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

        let referenceFrame = CGRect(origin: .zero,
            size: CGSize(width: spatialReferenceWidth,
                         height: spatialReferenceWidth * InkGeometry.pageAspect))
        // Tape nibs and even sample-less note sheets use padded grid bounds.
        let padded = spatialBounds(for: stroke, referenceFrame: referenceFrame)
        guard !padded.isNull, !padded.isEmpty else { return }
        let minCellX = Int(floor(padded.minX / spatialCell))
        let maxCellX = Int(floor(padded.maxX / spatialCell))
        let minCellY = Int(floor(padded.minY / spatialCell))
        let maxCellY = Int(floor(padded.maxY / spatialCell))
        for cellY in minCellY...maxCellY {
            for cellX in minCellX...maxCellX {
                let centerX = (CGFloat(cellX) + 0.5) * spatialCell
                let centerY = (CGFloat(cellY) + 0.5) * spatialCell
                spatialGrid[cellKey(centerX, centerY), default: []].append(stroke.id)
            }
        }
    }

    private func cellKey(_ x: CGFloat, _ y: CGFloat) -> Int {
        let cx = Int(floor(x / spatialCell)), cy = Int(floor(y / spatialCell))
        return (cx &* 73_856_093) ^ (cy &* 19_349_663)
    }

    /// Store padded sample bounds. Notes are queried by their paper rectangles;
    /// tapes use their real padded nib bounds rather than a global always-set.
    private func spatialBounds(for stroke: InkStroke, referenceFrame: CGRect) -> CGRect {
        if stroke.isNote {
            let note = StickyNoteGeometry.rect(stroke)
            let rect = CGRect(x: referenceFrame.minX + note.minX * referenceFrame.width,
                              y: referenceFrame.minY + note.minY * referenceFrame.height,
                              width: note.width * referenceFrame.width,
                              height: note.height * referenceFrame.height)
            return rect.insetBy(dx: -inkTileCandidateMargin,
                                dy: -inkTileCandidateMargin)
        }
        if stroke.isTable, let td = stroke.tableData {
            let b = td.bounds
            let rect = CGRect(x: referenceFrame.minX + b.minX * referenceFrame.width,
                              y: referenceFrame.minY + b.minY * referenceFrame.height,
                              width: b.width * referenceFrame.width,
                              height: b.height * referenceFrame.height)
            return rect.insetBy(dx: -inkTileCandidateMargin,
                                dy: -inkTileCandidateMargin)
        }
        if stroke.isImage || stroke.isText {
            let corners = stroke.isText
                ? TextBoxGeometry.corners(of: stroke)
                : ImageGeometry.corners(of: stroke)
            if let first = corners.first {
                var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
                for p in corners.dropFirst() {
                    minX = min(minX, p.x); maxX = max(maxX, p.x)
                    minY = min(minY, p.y); maxY = max(maxY, p.y)
                }
                let rect = CGRect(x: referenceFrame.minX + minX * referenceFrame.width,
                                  y: referenceFrame.minY + minY * referenceFrame.height,
                                  width: (maxX - minX) * referenceFrame.width,
                                  height: (maxY - minY) * referenceFrame.height)
                return rect.insetBy(dx: -inkTileCandidateMargin,
                                    dy: -inkTileCandidateMargin)
            }
        }
        guard let first = stroke.samples.first else { return .null }
        var minX = CGFloat(first.x), maxX = CGFloat(first.x)
        var minY = CGFloat(first.y), maxY = CGFloat(first.y)
        for sample in stroke.samples.dropFirst() {
            minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
            minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
        }
        let a = canvasPoint(Double(minX), Double(minY), frame: referenceFrame)
        let b = canvasPoint(Double(maxX), Double(maxY), frame: referenceFrame)
        let pad = inkPadding(for: stroke, frame: referenceFrame)
        let width = max(abs(b.x - a.x) + 2 * pad, inkWidth(for: stroke, frame: referenceFrame) * 4)
        let height = max(abs(b.y - a.y) + 2 * pad, inkWidth(for: stroke, frame: referenceFrame) * 4)
        return CGRect(x: (a.x + b.x - width) / 2,
                      y: (a.y + b.y - height) / 2, width: width, height: height)
    }

    /// Returns only indexed IDs whose padded bounds touch a dirty rectangle.
    /// Notes are added by rectangle queries; no page-wide always-rendered set.
    private func strokeIDs(near canvasRect: CGRect) -> Set<UUID> {
        guard !canvasRect.isNull, !canvasRect.isEmpty else { return [] }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else { return [] }
        let padded = canvasRect.insetBy(dx: -12, dy: -12)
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
        var result = Set<UUID>()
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

    // One renderer for the canvas and the screenshot: no UI chrome/handles are
    // captured in the exported paper image.
    private func drawInk(in ctx: CGContext, frame: CGRect,
                         includePredictedGhost: Bool = false,
                         limitedTo dirty: CGRect? = nil,
                         diagnosticFallback: Bool = false,
                         diagnosticStage: PerformanceDiagnostics.RenderStage = .canvas) {
        var limitedBuckets: [[Int]]?
        if let dirty {
            let referenceDirty = referenceRect(for: dirty, frame: pageFrame)
            let normalizedDirty = normalizedInkRect(referenceDirty)
            let candidates = strokes(intersecting: normalizedDirty)
            var candidateIDs = Set(candidates.map(\.id))
            for stroke in candidates {
                if let parent = stroke.noteParent { candidateIDs.insert(parent) }
            }
            var candidateIndices: [Int] = []
            for id in candidateIDs {
                candidateIndices.append(contentsOf: strokeIndicesByID[id] ?? [])
            }
            candidateIndices = Array(Set(candidateIndices)).sorted()
            if activePencil != nil, tool != .eraser, tool != .lasso,
               let liveIndex = page.strokes.indices.last,
               !candidateIndices.contains(liveIndex) {
                // The live stroke is deliberately not in the persistent spatial
                // index until lift; retain it in the rare vector-fallback path.
                candidateIndices.append(liveIndex)
            }
            if diagnosticFallback {
                performanceDiagnostics.increment(.vectorFallbackStrokes,
                                                 by: candidateIndices.count)
            }
            var buckets: [[Int]] = [[], [], [], []]
            for index in candidateIndices where page.strokes.indices.contains(index) {
                let layer = min(3, max(0, inkLayer(for: page.strokes[index])))
                buckets[layer].append(index)
            }
            limitedBuckets = buckets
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
                    renderInk(ink, in: ctx, frame: frame, preview: false,
                              stage: diagnosticStage)
                }
            }
            let positions = limitedBuckets?[layer] ?? layerBuckets[layer]
            if activePencil != nil && tool == .eraser {
                let ordered = orderedLayerIndices(positions, layer: layer)
                for index in ordered where page.strokes.indices.contains(index) {
                    if page.strokes[index].isTable { continue }
                    let visible = eraserWorkingStrokes[index] ?? [page.strokes[index]]
                    for stroke in visible {
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: diagnosticStage)
                    }
                }
            } else {
                let strokes = positions.map { page.strokes[$0] }
                for stroke in orderedLayerStrokes(strokes, layer: layer) {
                    if stroke.isTable { continue } // Tables render strictly between Highlighter (0) and Layer 1.
                    // During transfer, selected ink floats above all notes. Its
                    // original parent remains unchanged until touch-up/Undo.
                    if transformTouch != nil && selectedIDs.contains(stroke.id) &&
                       (stroke.noteParent != nil || dropTargetNoteID != nil &&
                        StickyNoteGeometry.canAttach(stroke)) { continue }
                    if stroke.id == page.strokes.last?.id, tool == .drawShape,
                       activePencil != nil, let shape = previewShape {
                        var preview = stroke
                        preview.setShape(shape)
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: diagnosticStage)
                        renderInk(preview, in: ctx, frame: frame, preview: true,
                                  stage: diagnosticStage)
                    } else {
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: diagnosticStage)
                    }
                }
            }
            if includePredictedGhost, let ghost = predictedGhostInk,
               inkLayer(for: ghost) == layer {
                drawPredictedGhost(in: ctx, frame: frame)
            }
            // V99 (#10): Dedicated Table layer rendered strictly ABOVE Highlighter (layer 0)
            // and strictly BELOW all non-highlighter ink, fills, shapes, text, images, and notes.
            if layer == 0 {
                let tableIndices = limitedBuckets?[1] ?? layerBuckets[1]
                for idx in tableIndices where page.strokes.indices.contains(idx) && page.strokes[idx].isTable {
                    renderInk(page.strokes[idx], in: ctx, frame: frame, preview: false,
                              stage: diagnosticStage)
                }
            }
        }
        if transformTouch != nil {
            for ink in selectedStrokes where
                (ink.noteParent != nil && dragSourceNoteID == nil) ||
                (dropTargetNoteID != nil && StickyNoteGeometry.canAttach(ink)) {
                renderInk(ink, in: ctx, frame: frame, preview: false,
                          stage: diagnosticStage)
            }
        }
        ctx.restoreGState()
    }

    private func noteFoldSize(_ rect: CGRect, collapsed: Bool,
                              frameWidth: CGFloat) -> CGFloat {
        StickyNoteGeometry.foldSize(in: rect, collapsed: collapsed, frameWidth: frameWidth)
    }

    private func notePath(_ rect: CGRect, collapsed: Bool,
                          frameWidth: CGFloat) -> UIBezierPath {
        if collapsed {
            let corner = StickyNoteGeometry.cornerRadius(in: rect, collapsed: true,
                                                         frameWidth: frameWidth)
            return UIBezierPath(roundedRect: rect, cornerRadius: corner)
        }
        // Unfolded sticky note: small fixed-page-size rounded corners with a
        // crisp 45° diagonal cut on the bottom-right corner.
        return StickyNoteGeometry.unfoldedPath(in: rect, frameWidth: frameWidth)
    }

    private func renderInk(_ stroke: InkStroke, in ctx: CGContext,
                           frame: CGRect, preview: Bool, opacity: CGFloat = 1,
                           cachedBase: Bool = false,
                           stage: PerformanceDiagnostics.RenderStage = .canvas) {
        let effectiveQuality = stage == .export ? RenderQualitySettings.default : renderQuality
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var diagnosticStep = 1
        var diagnosticSelectedSamples = 0
        var diagnosticPathPoints = 0
        var diagnosticGrainClouds = 0
        var diagnosticGrainParticles = 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.recordStrokeRender(stroke: stroke, stage: stage,
                    sourceStride: diagnosticStep,
                    selectedSampleCount: diagnosticSelectedSamples,
                    pathPointCount: diagnosticPathPoints, preview: preview,
                    cachedBase: cachedBase, opacity: Double(opacity),
                    grainClouds: diagnosticGrainClouds,
                    grainParticles: diagnosticGrainParticles,
                    quality: effectiveQuality,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        // Parent ownership is decided on touch-down. Preserve samples beyond
        // the note edges, but never paint them beyond the expanded note.
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Preview the *effective* parent during a drag, not the stale
        // stored parent. A target note clips immediately; outside shows the
        // whole ink until it is committed to the paper on release.
        let transferring = !cachedBase && transformTouch != nil &&
            selectedIDs.contains(stroke.id) &&
            (dropTargetNoteID != nil || dragSourceNoteID != nil)
        let parentID = transferring ? dropTargetNoteID : stroke.noteParent
        if let parentID {
            let source = cachedBase && transformTouch != nil ? transformBefore : page.strokes
            // Hide strokes attached to a folded note, but do NOT clip strokes
            // attached to an unfolded note — children may extend past the border.
            guard let index = strokeIndex[parentID], source.indices.contains(index),
                  source[index].id == parentID, source[index].isNote,
                  !source[index].noteCollapsed else { return }
        }
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        if stroke.isTable, let td = stroke.tableData {
            TableGeometry.drawTable(td, appearance: appearance,
                                    in: ctx, frame: frame)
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
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            let foldedColor = UIColor(red: red * 0.74, green: green * 0.74,
                                      blue: blue * 0.74, alpha: 1)
            let outlineColor = UIColor(red: red * 0.52, green: green * 0.52,
                                       blue: blue * 0.52, alpha: 1)
            let box = StickyNoteGeometry.rect(stroke)
            let noteRect = CGRect(x: frame.minX + box.minX * frame.width,
                y: frame.minY + box.minY * frame.height,
                width: box.width * frame.width, height: box.height * frame.height)
            // V84 crash fix: ALWAYS scale metrics from spatialReferenceWidth
            // (720 pt), never inkCacheBasePageWidth (which is 0 under PencilKit
            // projection and previously caused a 5040pt blur -> 1.92 GB OOM).
            let metricScale = max(0.25, frame.width / spatialReferenceWidth)
            if stroke.noteCollapsed {
                // Folded note: fixed page-size modern outlined folded-document
                // icon anchored at the unfolded note's top-left corner, tinted
                // in the note's color (vecteezy thin-outline document style).
                let strokeW = max(1.0, 1.8 * metricScale)
                let docRect = noteRect.insetBy(dx: strokeW * 0.6, dy: strokeW * 0.6)
                let fold = min(docRect.width * 0.34, docRect.height * 0.30)
                let r = min(2.2 * metricScale, docRect.width / 6, docRect.height / 6)
                let bodyPath = UIBezierPath()
                bodyPath.move(to: CGPoint(x: docRect.minX + r, y: docRect.minY))
                bodyPath.addLine(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY))
                bodyPath.addLine(to: CGPoint(x: docRect.maxX, y: docRect.minY + fold))
                bodyPath.addLine(to: CGPoint(x: docRect.maxX, y: docRect.maxY - r))
                bodyPath.addQuadCurve(to: CGPoint(x: docRect.maxX - r, y: docRect.maxY),
                                      controlPoint: CGPoint(x: docRect.maxX, y: docRect.maxY))
                bodyPath.addLine(to: CGPoint(x: docRect.minX + r, y: docRect.maxY))
                bodyPath.addQuadCurve(to: CGPoint(x: docRect.minX, y: docRect.maxY - r),
                                      controlPoint: CGPoint(x: docRect.minX, y: docRect.maxY))
                bodyPath.addLine(to: CGPoint(x: docRect.minX, y: docRect.minY + r))
                bodyPath.addQuadCurve(to: CGPoint(x: docRect.minX + r, y: docRect.minY),
                                      controlPoint: CGPoint(x: docRect.minX, y: docRect.minY))
                bodyPath.close()

                ctx.setShadow(offset: CGSize(width: 0, height: 1.5 * metricScale),
                              blur: 3.5 * metricScale,
                              color: UIColor.black.withAlphaComponent(0.14).cgColor)
                // Soft paper-tinted fill inside the outlined folded document icon.
                color.withAlphaComponent(0.32).setFill()
                bodyPath.fill()
                ctx.setShadow(offset: .zero, blur: 0)

                // Clean thin outline + top-right dog-ear fold crease + subtle note lines.
                outlineColor.setStroke()
                bodyPath.lineWidth = strokeW
                bodyPath.lineJoinStyle = .round
                bodyPath.lineCapStyle = .round
                bodyPath.stroke()

                let dogEar = UIBezierPath()
                dogEar.move(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY))
                dogEar.addLine(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY + fold))
                dogEar.addLine(to: CGPoint(x: docRect.maxX, y: docRect.minY + fold))
                dogEar.lineWidth = strokeW
                dogEar.lineJoinStyle = .round
                dogEar.lineCapStyle = .round
                dogEar.stroke()

                let lineInsetX = docRect.width * 0.22
                let lineX0 = docRect.minX + lineInsetX
                let lineX1 = docRect.maxX - lineInsetX
                let lineYs: [CGFloat] = [
                    docRect.minY + docRect.height * 0.50,
                    docRect.minY + docRect.height * 0.66,
                    docRect.minY + docRect.height * 0.80
                ]
                for (i, ly) in lineYs.enumerated() {
                    let endX = i == 2 ? (lineX0 + (lineX1 - lineX0) * 0.62) : lineX1
                    let rule = UIBezierPath()
                    rule.move(to: CGPoint(x: lineX0, y: ly))
                    rule.addLine(to: CGPoint(x: endX, y: ly))
                    rule.lineWidth = max(0.8, strokeW * 0.78)
                    rule.lineCapStyle = .round
                    rule.stroke()
                }
                return
            }
            // Unfolded sticky note: crisp diagonal bottom-right cut, fixed
            // page-size rounded corners, subtle drop shadow, and inward-folded
            // darker triangle.
            let silhouette = notePath(noteRect, collapsed: false, frameWidth: frame.width)
            ctx.setShadow(offset: CGSize(width: 0, height: 2.5 * metricScale),
                          blur: 6.5 * metricScale,
                          color: UIColor.black.withAlphaComponent(0.16).cgColor)
            color.setFill()
            silhouette.fill()
            ctx.setShadow(offset: .zero, blur: 0)

            let fold = noteFoldSize(noteRect, collapsed: false, frameWidth: frame.width)
            let triangle = StickyNoteGeometry.foldTriangle(in: noteRect, size: fold)
            ctx.saveGState()
            ctx.addPath(silhouette.cgPath)
            ctx.clip(using: .evenOdd)
            ctx.setShadow(offset: CGSize(width: -1.0 * metricScale,
                                          height: 1.5 * metricScale),
                          blur: 3.5 * metricScale,
                          color: UIColor.black.withAlphaComponent(0.24).cgColor)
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
        // One floor for hover, live ink and committed ink. The old 0.7 pt
        // (1.35 pt ballpoint) clamp made 0.1 mm already thicker while drawing.
        let minimumWidth: CGFloat = 0.05
        let width = max(minimumWidth, CGFloat(mm / 148) * frame.width)
        // A session-only display control increases this stride below 100%.
        // The original sample array remains untouched for hit-testing, lasso,
        // editing, and erasing; endpoints are always retained.
        let baseStep = max(1, stroke.samples.count / (stroke.tool == .pencil ? 140 : 700))
        let step = max(1, Int(ceil(Double(baseStep) / effectiveQuality.pointDetailScale)))
        diagnosticStep = step
        var sourceIndices = Array(stride(from: 0, to: stroke.samples.count, by: step))
        if let last = stroke.samples.indices.last, sourceIndices.last != last { sourceIndices.append(last) }
        diagnosticSelectedSamples = sourceIndices.count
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
        diagnosticPathPoints = points.count
        guard let first = points.first else { return }
        ctx.saveGState()
        let alpha: CGFloat = (preview ? 0.5 :
            stroke.tool == .highlighter ? CGFloat(appearance.markerOpacity) : 1) * opacity
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if stroke.tool == .pencil && !stroke.isClosedFragment {
            // Pre-baked paper-tooth masks stamp smoothly along each segment so
            // live colored-pencil shading stays soft, fast, and grain-matched
            // to PencilKit's native .pencil projection.
            var softenedForce: CGFloat = CGFloat(stroke.samples[sourceIndices[0]].force)
            let pixelScale = frame.width / max(1, pageSize.width)
            for index in points.indices {
                let end = stroke.samples[sourceIndices[index]]
                let start = stroke.samples[sourceIndices[max(0, index - 1)]]
                let previous = points[max(0, index - 1)]
                let dist = index == 0 ? CGFloat(0) : hypot(points[index].x - previous.x,
                                                           points[index].y - previous.y)
                let endAlt = appearance.pencilTilt ? CGFloat(end.altitude) : (.pi / 2)
                let step = PencilGrain.stampStep(diameter: width, altitude: endAlt,
                                                 tiltEnabled: appearance.pencilTilt)
                let subdivisions: Int = index == 0 ? 0 : min(8, max(1, Int(ceil(dist / step))))
                for part in (index == 0 ? 0 : 1)...subdivisions {
                    let fraction = index == 0 ? CGFloat(0) : CGFloat(part) / CGFloat(subdivisions)
                    let center = CGPoint(x: previous.x + (points[index].x - previous.x) * fraction,
                                         y: previous.y + (points[index].y - previous.y) * fraction)
                    let nx = CGFloat(start.x) + (CGFloat(end.x) - CGFloat(start.x)) * fraction
                    let ny = CGFloat(start.y) + (CGFloat(end.y) - CGFloat(start.y)) * fraction
                    let rawForce = CGFloat(start.force) + (CGFloat(end.force) - CGFloat(start.force)) * fraction
                    softenedForce += (rawForce - softenedForce) * 0.35
                    let altitude = CGFloat(start.altitude) +
                        (CGFloat(end.altitude) - CGFloat(start.altitude)) * fraction
                    let angleDelta: CGFloat = CGFloat(end.azimuth - start.azimuth)
                    let shortestTurn: CGFloat = atan2(sin(angleDelta), cos(angleDelta))
                    let azimuth: CGFloat = CGFloat(start.azimuth) + shortestTurn * fraction
                    let emittedGrains = PencilGrain.draw(in: ctx, at: center, diameter: width,
                        altitude: appearance.pencilTilt ? altitude : .pi / 2,
                        azimuth: azimuth,
                        force: appearance.pencilPressure ? softenedForce : 0.65,
                        seed: PencilGrain.seed(x: nx, y: ny, sequence: index * 11 + part),
                        opacity: (preview ? 0.5 : 1) * opacity, previewQuality: preview,
                        particleScale: pixelScale,
                        densityScale: CGFloat(effectiveQuality.pencilGrainScale),
                        pressureEnabled: appearance.pencilPressure,
                        tiltEnabled: appearance.pencilTilt,
                        pageFrame: frame)
                    diagnosticGrainClouds += 1
                    diagnosticGrainParticles += emittedGrains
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
                let force = appearance.speedPressure ? CGFloat(0.28) :
                    max(0.05, min(1, CGFloat(stroke.samples[0].force)))
                diameter = max(0.7, width * FountainNib.widthFactor(force: force,
                    sensitivity: appearance.pressure))
            } else { diameter = width }
            if stroke.tool == .tape ||
               (stroke.tool == .highlighter && appearance.kind == "rounded") {
                if stroke.tool == .highlighter {
                    // Default upright ("tower") nib orientation (+π/2).
                    let roll = (appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0) + .pi / 2
                    ctx.addPath(MarkerNib.sweptPath(points: [first], inkWidth: diameter,
                                                     rolls: [roll]))
                } else {
                    let nib = TapeNib.sweptPath(points: [first], height: max(8, diameter),
                        rolls: [appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0])
                    if !stroke.tapeRevealed {
                        ctx.saveGState()
                        let offset = 1.5 * frame.width / PencilKitProjectionView.referenceSize.width
                        ctx.translateBy(x: 0, y: offset)
                        ctx.addPath(nib)
                        ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)
                        ctx.fillPath()
                        ctx.restoreGState()
                    }
                    ctx.addPath(nib)
                    ctx.setFillColor(color.withAlphaComponent(stroke.tapeRevealed ? 0.38 : 1).cgColor)
                }
                ctx.fillPath()
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.28) :
                    max(0.05, min(1, CGFloat(stroke.samples[0].force)))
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
            // V84: Revealed tape drops its shadow and turns semi-transparent.
            if !stroke.tapeRevealed {
                ctx.saveGState()
                let offset = 1.5 * frame.width / PencilKitProjectionView.referenceSize.width
                ctx.translateBy(x: 0, y: offset)
                ctx.addPath(ribbon)
                ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(ribbon)
            ctx.setFillColor(color.withAlphaComponent(stroke.tapeRevealed ? 0.38 : 1).cgColor)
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
                // Default upright ("tower") nib orientation (+π/2) when Pencil
                // rotation is off or unavailable; Pencil Pro roll rotates around it.
                rolls = sourceIndices.map { index in
                    (appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0) + .pi / 2
                }
            }
            ctx.addPath(MarkerNib.sweptPath(points: points, inkWidth: width, rolls: rolls))
            ctx.fillPath()
        } else if stroke.tool == .fineliner && appearance.kind == "fountain" &&
                  !(appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape) {
            // V96 (#9): Unified zoom-invariant force curve matching PencilKitProjectionView
            // pixel-for-pixel (no start flicker, smooth speed pressure, clean high sharpness).
            let mappedSamples = sourceIndices.map { stroke.samples[$0] }
            let forces = FountainNib.resolvedForces(
                samples: mappedSamples,
                speedPressure: appearance.speedPressure)
            let rolls = mappedSamples.map { -CGFloat($0.roll) }
            // V97 (#3): Always taper the active live stroke tip as if it were the final tip end
            // so "Schärfe der Spitze" shows live while drawing instead of snapping on lift.
            ctx.addPath(FountainNib.sweptPath(points: points, forces: forces,
                rolls: rolls, baseWidth: width, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation,
                taperStart: true, taperEnd: true))
            ctx.fillPath()
        } else if stroke.tool == .fineliner && appearance.kind == "brush" &&
                  !(appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape) {
            let brushSamples = sourceIndices.map { stroke.samples[$0] }
            let widths = BrushNib.strokeWidths(
                points: points, samples: brushSamples, baseWidth: width,
                pageWidth: frame.width, sensitivity: appearance.pressure,
                initialForce: points.count > 1 ? brushHoverForce : nil)
            ctx.addPath(BrushNib.sweptPath(points: points, widths: widths))
            ctx.fillPath()
        } else if (stroke.tool == .pencil ||
                  (stroke.tool == .fineliner && appearance.kind != "ballpoint")) &&
                  !(appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape) {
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
            // Deduplicate near-coincident points that can make Core Graphics
            // compute degenerate zero-length tangents or clip round caps flat.
            var curvePoints: [CGPoint] = [first]
            curvePoints.reserveCapacity(points.count)
            for point in points.dropFirst().dropLast() {
                if let previous = curvePoints.last,
                   hypot(point.x - previous.x, point.y - previous.y) >= 0.15 {
                    curvePoints.append(point)
                }
            }
            if let last = points.last {
                if let previous = curvePoints.last,
                   hypot(last.x - previous.x, last.y - previous.y) >= 0.15 {
                    curvePoints.append(last)
                } else if curvePoints.count > 1 {
                    curvePoints[curvePoints.count - 1] = last
                }
            }
            if curvePoints.count == 1 {
                let dot = curvePoints[0]
                ctx.fillEllipse(in: CGRect(x: dot.x - width / 2,
                                           y: dot.y - width / 2,
                                           width: width, height: width))
            } else {
                ctx.beginPath()
                ctx.move(to: curvePoints[0])
                if stroke.shape != nil || stroke.tool == .tape || stroke.wasShapeFragment {
                    for point in curvePoints.dropFirst() { ctx.addLine(to: point) }
                } else {
                    for i in 0..<(curvePoints.count - 1) {
                        let a = curvePoints[max(0, i - 1)], b = curvePoints[i]
                        let c = curvePoints[i + 1], d = curvePoints[min(curvePoints.count - 1, i + 2)]
                        let segX = c.x - b.x, segY = c.y - b.y
                        let segLength = hypot(segX, segY)
                        guard segLength > 0.0001 else { continue }
                        var t1x = (c.x - a.x) / 6, t1y = (c.y - a.y) / 6
                        var t2x = (d.x - b.x) / 6, t2y = (d.y - b.y) / 6
                        // Prevent backward hairpin cusps when short start/end
                        // samples sit next to a longer segment so round caps
                        // always render as full semicircles.
                        if (t1x * segX + t1y * segY) < 0 {
                            t1x = segX / 3; t1y = segY / 3
                        }
                        if (t2x * segX + t2y * segY) < 0 {
                            t2x = segX / 3; t2y = segY / 3
                        }
                        let maxHandle = segLength * 0.45
                        let len1 = hypot(t1x, t1y)
                        if len1 > maxHandle {
                            let scale = maxHandle / len1
                            t1x *= scale; t1y *= scale
                        }
                        let len2 = hypot(t2x, t2y)
                        if len2 > maxHandle {
                            let scale = maxHandle / len2
                            t2x *= scale; t2y *= scale
                        }
                        ctx.addCurve(to: c,
                            control1: CGPoint(x: b.x + t1x, y: b.y + t1y),
                            control2: CGPoint(x: c.x - t2x, y: c.y - t2y))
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
                    ctx.move(to: curvePoints[0])
                    for point in curvePoints.dropFirst() { ctx.addLine(to: point) }
                }
                // V97 (#15): For filled arrowheads, trim the stroked shaft slightly back
                // so the round line cap never pokes past the sharp triangular arrowhead tip.
                if let shape = stroke.shape, shape.hasArrowheads,
                   (shape.startArrowhead == .filled || shape.endArrowhead == .filled) {
                    let trimmed = DynamicCurveGeometry.trimmedStrokePoints(
                        curvePoints, lineWidth: width,
                        startStyle: shape.startArrowhead,
                        endStyle: shape.endArrowhead)
                    if trimmed.count >= 2 {
                        ctx.beginPath()
                        ctx.move(to: trimmed[0])
                        for pt in trimmed.dropFirst() { ctx.addLine(to: pt) }
                    }
                }
                if !(appearance.hideOutline && stroke.isClosedGeometricShape) {
                    ctx.strokePath()
                }
            }
            ctx.setLineDash(phase: 0, lengths: [])
            // V97 (#15): Render start & end arrowheads in live / overlay / Sticky Note contexts.
            if let shape = stroke.shape, shape.hasArrowheads, curvePoints.count >= 2 {
                DynamicCurveGeometry.drawArrowheads(
                    in: ctx, points: curvePoints, lineWidth: width,
                    color: color.withAlphaComponent(alpha),
                    startStyle: shape.startArrowhead,
                    endStyle: shape.endArrowhead)
            }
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
        // V88 (#9): Use sub-pixel preciseLocation for lower jitter and tighter tip tracking.
        let p = normalized(touch.preciseLocation(in: self))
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

    private func existingStraightLinePairs(excludingCurrent: Bool,
                                           excludingIDs: Set<UUID> = []) -> [(CGPoint, CGPoint)] {
        let count = max(0, page.strokes.count - (excludingCurrent ? 1 : 0))
        var pairs: [(CGPoint, CGPoint)] = []
        for index in 0..<count {
            let stroke = page.strokes[index]
            if excludingIDs.contains(stroke.id) { continue }
            guard stroke.tool == .fineliner || stroke.tool == .drawShape,
                  let shape = stroke.shape else { continue }
            if shape.kind == .line {
                pairs.append((shape.start, shape.end))
            } else if shape.kind == .polyline && shape.vertices.count == 2 {
                pairs.append((shape.vertices[0], shape.vertices[1]))
            }
        }
        return pairs
    }

    private func isAnchorBlockedByConnectedLine(_ anchor: CGPoint,
                                                connectedStart: CGPoint,
                                                excludingCurrent: Bool,
                                                excludingIDs: Set<UUID> = []) -> Bool {
        let reach = 15 / max(1, pageFrame.width)
        func physDist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(a.x - b.x, (a.y - b.y) * InkGeometry.pageAspect)
        }
        if physDist(anchor, connectedStart) < reach { return true }
        for (p0, p1) in existingStraightLinePairs(excludingCurrent: excludingCurrent,
                                                  excludingIDs: excludingIDs) {
            if physDist(connectedStart, p0) < reach && physDist(anchor, p1) < reach { return true }
            if physDist(connectedStart, p1) < reach && physDist(anchor, p0) < reach { return true }
        }
        return false
    }

    private func nearestShapeAnchor(to position: CGPoint, excludingCurrent: Bool,
                                    excludingIDs: Set<UUID> = [],
                                    family: PenFamily? = nil,
                                    connectedLineStart: CGPoint? = nil,
                                    excludingAnchor: CGPoint? = nil) -> CGPoint? {
        // Fingertip placement and Pencil-tip occlusion need a real snap zone.
        // Keep the same physical screen-space distance on both page axes.
        let reach = 15 / max(1, pageFrame.width)
        func physDist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(a.x - b.x, (a.y - b.y) * InkGeometry.pageAspect)
        }
        let count = max(0, page.strokes.count - (excludingCurrent ? 1 : 0))
        let candidateIndices: [Int]
        if page.strokes.count < 20 || spatialGrid.isEmpty {
            // Tiny pages are cheaper to scan; an unbuilt grid must never omit anchors.
            candidateIndices = Array(0..<count)
        } else {
            let frame = pageFrame
            let radiusX = reach * frame.width
            let radiusY = (reach / InkGeometry.pageAspect) * frame.height
            let query = CGRect(
                x: frame.minX + position.x * frame.width - radiusX,
                y: frame.minY + position.y * frame.height - radiusY,
                width: 2 * radiusX, height: 2 * radiusY)
            let candidateIDs = strokeIDs(near: query)
            var nearby: [Int] = []
            for id in candidateIDs {
                if let indices = strokeIndicesByID[id] {
                    nearby.append(contentsOf: indices.filter { $0 < count })
                }
            }
            candidateIndices = nearby.sorted()
        }
        var closest: CGPoint?
        var bestDistance = reach
        func consider(_ candidate: CGPoint) {
            if let connectedLineStart, physDist(candidate, connectedLineStart) < reach { return }
            if let excludingAnchor, physDist(candidate, excludingAnchor) < reach { return }
            let distance = physDist(candidate, position)
            if distance < bestDistance { closest = candidate; bestDistance = distance }
        }
        for index in candidateIndices {
            let stroke = page.strokes[index]
            if excludingIDs.contains(stroke.id) { continue }
            let targetFamily = family ?? activePenFamily
            // Snapping is exclusively supported for Main Pen and Draw Shape
            // (*-marked shapes: line, curve, polyline). Never snap Highlighter,
            // Pencil, Tape, circles, ovals, or rectangles.
            guard targetFamily == .main || targetFamily == .shape,
                  stroke.tool == .fineliner || stroke.tool == .drawShape else { continue }
            if let shape = stroke.shape, shape.kind.supportsShapeSnapping {
                // V95: If two straight lines are already connected at one endpoint,
                // never allow snapping to the other endpoint of that same straight line.
                if let connectedLineStart {
                    let isStraightLine = shape.kind == .line ||
                        (shape.kind == .polyline && shape.vertices.count == 2)
                    if isStraightLine {
                        let p0 = shape.kind == .line ? shape.start : shape.vertices[0]
                        let p1 = shape.kind == .line ? shape.end : shape.vertices[1]
                        if physDist(connectedLineStart, p0) < reach ||
                           physDist(connectedLineStart, p1) < reach {
                            continue
                        }
                    }
                }
                for anchor in shape.anchors() { consider(anchor) }
            }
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
        emitCanvasSnapFeedback(at: location, pathCompleted: false, isPencil: true)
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
                                touch: UITouch? = nil,
                                step: CGFloat = .pi / 4,
                                emitHaptics: Bool = true) -> CGPoint {
        let dx = target.x - start.x
        let dy = (target.y - start.y) * InkGeometry.pageAspect
        let length = hypot(dx, dy)
        guard length * pageFrame.width > 18 else {
            angleSnapDirection = nil
            return target
        }
        let angle = atan2(dy, dx)
        let eighthTurn = step
        let direction = Int((angle / eighthTurn).rounded())
        let snappedAngle = CGFloat(direction) * eighthTurn
        let angularDistance = abs(atan2(sin(angle - snappedAngle), cos(angle - snappedAngle)))
        let threshold: CGFloat = step >= (.pi / 2 - 0.01) ? (9 * .pi / 180) : (.pi / 30)
        guard angularDistance < threshold else {
            angleSnapDirection = nil
            return target
        }
        if angleSnapDirection != direction {
            angleSnapDirection = direction
            if emitHaptics {
                let location = touch?.location(in: self) ?? CGPoint(
                    x: pageFrame.minX + target.x * pageFrame.width,
                    y: pageFrame.minY + target.y * pageFrame.height)
                emitCanvasSnapFeedback(at: location, pathCompleted: false,
                                       isPencil: touch?.type != .direct)
            }
        }
        return CGPoint(x: start.x + length * cos(snappedAngle),
                       y: start.y + length * sin(snappedAngle) / InkGeometry.pageAspect)
    }

    private func snappingRecognizedLine(_ shape: InkShape, touch: UITouch?,
                                        emitHaptics: Bool = true) -> InkShape {
        guard shape.kind == .line else { return shape }
        if penSettings.options(.shape).alignShapes,
           let endpointAnchor = nearestShapeAnchor(to: shape.end, excludingCurrent: true,
                                                   family: .shape,
                                                   connectedLineStart: shape.start) {
            angleSnapDirection = nil
            if emitHaptics { reportSnap(endpointAnchor, tip: shape.end) }
            var anchoredLine = shape
            anchoredLine.end = endpointAnchor
            return anchoredLine
        }
        var line = shape
        line.end = snappedLineEnd(from: shape.start, toward: shape.end,
                                  touch: touch, emitHaptics: emitHaptics)
        return line
    }

    /// Snaps a straight highlighter line onto the nearest 90° horizontal or
    /// vertical axis when the physical endpoint angle lies within ±9°.
    private func snappingHighlighterLineToRightAngle(_ shape: InkShape) -> InkShape {
        guard shape.kind == .line else { return shape }
        let dx = shape.end.x - shape.start.x
        let dy = (shape.end.y - shape.start.y) * InkGeometry.pageAspect
        guard hypot(dx, dy) > 0.0001 else { return shape }
        let angle = atan2(dy, dx)
        let quarterTurn = CGFloat.pi / 2
        let nearestStep = Int((angle / quarterTurn).rounded())
        let snappedAngle = CGFloat(nearestStep) * quarterTurn
        let angularDistance = abs(atan2(sin(angle - snappedAngle),
                                        cos(angle - snappedAngle)))
        let threshold: CGFloat = 9 * .pi / 180
        guard angularDistance <= threshold else { return shape }
        var snapped = shape
        if abs(nearestStep) % 2 == 0 {
            snapped.end = CGPoint(x: shape.end.x, y: shape.start.y)
        } else {
            snapped.end = CGPoint(x: shape.start.x, y: shape.end.y)
        }
        return snapped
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
        // Cover the physical eraser and the widest changed nib, with only a
        // small antialiasing margin; a fixed 64pt border inflated every redraw.
        let padding = eraserRadius + max(8, inkPadding)
        return CGRect(x: frame.minX + minX * frame.width - padding,
                      y: frame.minY + minY * frame.height - padding,
                      width: (maxX - minX) * frame.width + 2 * padding,
                      height: (maxY - minY) * frame.height + 2 * padding)
    }

    private func clearPrecisionEraserHandoff() {
        precisionEraserSwapFallbackWork?.cancel()
        precisionEraserSwapFallbackWork = nil
        precisionEraserAwaitingSwap = false
        precisionEraserHandoffPieces.removeAll(keepingCapacity: true)
    }

    private func eraseAtPoints(_ points: [CGPoint]) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.eraserWork,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        guard !points.isEmpty else { return }
        if let id = eraserNoteID, indexedNoteIndex(withID: id) == nil { return }
        performanceDiagnostics.increment(.eraserSweepPoints, by: points.count)

        // Query the existing spatial index once for the coalesced eraser sweep. The page stays
        // immutable during contact, so its IDs, bounds, and indices stay valid.
        let frame = pageFrame
        let localFrame = CGRect(origin: .zero, size: frame.size)
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        let sweep = eraserSweepRect(for: points, frame: frame, inkPadding: 0)
        let candidateIDs = strokeIDs(near: sweep)
        var candidateIndices: [Int] = []
        for id in candidateIDs {
            candidateIndices.append(contentsOf: strokeIndicesByID[id] ?? [])
        }
        candidateIndices = Array(Set(candidateIndices)).sorted()
        performanceDiagnostics.increment(.eraserCandidates, by: candidateIndices.count)

        var changedRegion = eraserDirtyRegion
        var projectionChanged = false
        var changedInkPadding: CGFloat = 0
        var changedShapeBounds = CGRect.null
        var newlyHiddenPrecisionRects: [CGRect] = []
        var changedNoteInk = false
        for index in candidateIndices where page.strokes.indices.contains(index) {
            let original = page.strokes[index]
            // An eraser gesture is constrained to its initial note or paper
            // region. Sheets, inserted images, and unchecked tool families are safe.
            guard !original.isNote, !original.isImage, original.noteParent == eraserNoteID,
                  filtered(original, lasso: false) else { continue }
            let paintedRadius = eraserRadiusInPage +
                CGFloat(max(0.1, original.appearance.widthMM) / 148) / 2
            if let bounds = strokeBoundsCache[original.id], !bounds.isNull {
                let padded = bounds.insetBy(dx: -paintedRadius,
                    dy: -paintedRadius / InkGeometry.pageAspect)
                guard points.contains(where: { padded.contains($0) }) else { continue }
            }

            let current = eraserWorkingStrokes[index] ?? [original]
            let pieces: [InkStroke]
            switch eraserMode {
            case .stroke:
                pieces = InkGeometry.eraseWholeStrokes(current, along: points,
                                                       radius: paintedRadius)
            case .precision:
                pieces = InkGeometry.erasePrecision(current, along: points,
                                                    radius: paintedRadius)
            case .standard:
                pieces = InkGeometry.erase(current, along: points,
                                           radius: paintedRadius)
            }
            guard pieces != current else { continue }
            projectionChanged = true
            eraserWorkingStrokes[index] = pieces.map { piece in
                var kept = piece
                kept.noteParent = original.noteParent
                return kept
            }
            let affected = dirtyRect(for: original, frame: localFrame)
            changedRegion = changedRegion.isNull ? affected : changedRegion.union(affected)
            changedInkPadding = max(changedInkPadding, inkPadding(for: original, frame: frame))
            let refAffected = dirtyRect(for: original, frame: refFrame)
            // V92 Unified Hide-Once Eraser across ALL 3 modes (.precision, .standard, .stroke)
            // for both paper strokes AND Sticky Note children: hide each touched stroke ONCE
            // in Layer 0/1 tiles and render remaining fragments at 120 FPS on the live overlay!
            if precisionEraserHiddenIDs.insert(original.id).inserted {
                if !refAffected.isNull && !refAffected.isEmpty {
                    newlyHiddenPrecisionRects.append(refAffected)
                }
                if let parentID = original.noteParent, let parentNote = indexedStroke(withID: parentID) {
                    let parentRect = dirtyRect(for: parentNote, frame: refFrame)
                    if !parentRect.isNull && !parentRect.isEmpty {
                        newlyHiddenPrecisionRects.append(parentRect)
                    }
                    changedNoteInk = true
                    precisionEraserActiveLayers.insert(3)
                } else {
                    precisionEraserActiveLayers.insert(inkLayer(for: original))
                }
            }
            if original.shape != nil {
                let shapeBounds = spatialBounds(for: original, referenceFrame: localFrame)
                if !shapeBounds.isNull {
                    changedShapeBounds = changedShapeBounds.isNull
                        ? shapeBounds : changedShapeBounds.union(shapeBounds)
                }
            }
        }
        if projectionChanged {
            if pencilKitProjection.superview != nil {
                // Zero mid-drag tile re-bakes in ALL 3 eraser modes (.precision, .standard, .stroke):
                // hide newly-touched strokes once and redraw ONLY the lightweight live overlay!
                if !newlyHiddenPrecisionRects.isEmpty {
                    syncProjectionHiddenStrokeIDs(dirtyRects: newlyHiddenPrecisionRects,
                                                  allowsHighResolutionRefresh: true)
                    syncActiveLiveOverlayLayers()
                }
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
                if changedNoteInk { pencilKitProjection.invalidateDecorations() }
            } else {
                pencilKitModelRevision &+= 1
            }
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

    private func finishEraserPreview(cancelled: Bool) {
        let hadPrecisionHidden = !precisionEraserHiddenIDs.isEmpty
        guard !eraserWorkingStrokes.isEmpty || hadPrecisionHidden else { return }
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        var editedRefRects: [CGRect] = []
        for index in eraserWorkingStrokes.keys where page.strokes.indices.contains(index) {
            let orig = page.strokes[index]
            let rect = dirtyRect(for: orig, frame: refFrame)
            if !rect.isNull && !rect.isEmpty { editedRefRects.append(rect) }
            if let parentID = orig.noteParent, let parentNote = indexedStroke(withID: parentID) {
                let parentRect = dirtyRect(for: parentNote, frame: refFrame)
                if !parentRect.isNull && !parentRect.isEmpty { editedRefRects.append(parentRect) }
            }
        }
        if hadPrecisionHidden && !cancelled {
            var handoff: [Int: [InkStroke]] = [:]
            for (index, pieces) in eraserWorkingStrokes where page.strokes.indices.contains(index) {
                let orig = page.strokes[index]
                let layer = orig.noteParent != nil ? 3 : inkLayer(for: orig)
                handoff[layer, default: []].append(contentsOf: pieces)
            }
            clearPrecisionEraserHandoff()
            if !handoff.isEmpty {
                precisionEraserHandoffPieces = handoff
                precisionEraserAwaitingSwap = true
                let fallback = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.clearPrecisionEraserHandoff()
                    self.syncActiveLiveOverlayLayers()
                }
                precisionEraserSwapFallbackWork = fallback
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: fallback)
            }
        } else {
            clearPrecisionEraserHandoff()
        }
        precisionEraserHiddenIDs.removeAll(keepingCapacity: true)
        precisionEraserActiveLayers.removeAll(keepingCapacity: true)
        if !cancelled {
            let edited = eraserWorkingStrokes
            let originalPage = page.strokes
            let previousSuppress = suppressPencilKitModelSync
            if pencilKitProjection.superview != nil { suppressPencilKitModelSync = true }
            page.strokes = originalPage.indices.flatMap { index in
                let original = originalPage[index]
                guard let pieces = edited[index] else { return [original] }
                return pieces.map { piece in
                    var kept = piece
                    kept.noteParent = original.noteParent
                    return kept
                }
            }
            suppressPencilKitModelSync = previousSuppress
            // V84: Rebuild stroke/spatial index immediately so precision-erased
            // Bezier curves and polyline fragments are selectable right away.
            rebuildStrokeIndex()
        }
        eraserWorkingStrokes.removeAll(keepingCapacity: true)
        if pencilKitProjection.superview != nil {
            let dirtyList = editedRefRects.isEmpty ? nil : editedRefRects
            syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList,
                                          allowsHighResolutionRefresh: false)
            if !cancelled {
                pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                    force: true, dirtyRects: dirtyList,
                    preserveUnaffectedTiles: dirtyList != nil,
                    allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
            } else if hadPrecisionHidden {
                pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                    force: true, dirtyRects: dirtyList,
                    preserveUnaffectedTiles: dirtyList != nil,
                    allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
            }
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        }
    }

    private func currentAppearance() -> InkAppearance {
        let options = penSettings.options(activePenFamily)
        let subtype = options.subtype
        let pattern = options.patterns[options.activeSize]
        // V99 (#6): Dashed or dotted lines in Fountain or Brush mode render & behave like
        // Fineliner ("ballpoint") while preserving the active tool's stabilization and other settings.
        let effectiveKind = (tool == .fineliner && pattern != .solid &&
                             (options.activeKind == "fountain" || options.activeKind == "brush"))
            ? "ballpoint"
            : options.activeKind
        return InkAppearance(color: options.colors[options.activeColor],
                             widthMM: options.sizes[options.activeSize],
                             pattern: pattern,
                             kind: effectiveKind,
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

    /// V91 (#6): Very slightly adapt Apple Pencil prediction depth to drawing speed —
    /// keep slow handwriting tight (no overshoot) while giving fast strokes full
    /// prediction plus a subtle sub-frame tip lead (<= 3.5 pt).
    private func speedAdaptivePredictedSamples(from predictions: [UITouch]) -> [StrokeSample] {
        let speedFactor = max(0.0, min(1.0, (liveStrokeSpeedPtPerSec - 180.0) / 1400.0))
        let kept = speedFactor < 0.22 ? Array(predictions.prefix(2)) : predictions
        var ghosts = kept.map { sample($0) }
        if speedFactor >= 0.35, let tail = ghosts.last,
           let prev = (ghosts.count >= 2 ? ghosts[ghosts.count - 2] : page.strokes.last?.samples.last) {
            let dx = tail.x - prev.x
            let dy = tail.y - prev.y
            let stepPt = hypot(dx * Double(pageFrame.width), dy * Double(pageFrame.height))
            if stepPt > 0.5 && stepPt < 28 {
                let lead = min(0.22 * Double(speedFactor), 3.5 / max(1.0, stepPt))
                var extended = tail
                extended.x = tail.x + dx * lead
                extended.y = tail.y + dy * lead
                ghosts.append(extended)
            }
        }
        return ghosts
    }

    private func drawPencil(_ touch: UITouch, event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.pencilUpdate,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let previousPrediction = clearPredictedGhost()
        guard tool != .lasso, preparedTool == nil else {
            invalidateInk(previousPrediction)
            return
        }
        suppressPencilKitModelSync = true
        defer {
            suppressPencilKitModelSync = false
            syncPencilKitProjection()
        }
        // Prepared tools never deposit ink or erase existing content.
        // Hover gestures pause on contact; UITouch supplies the Pencil pose
        // while writing or erasing, including when the tip leaves the page.
        trackPencilPose(touch)
        let updates = event?.coalescedTouches(for: touch) ?? [touch]
        performanceDiagnostics.increment(.pencilSamplesProcessed, by: updates.count)
        performanceDiagnostics.increment(.coalescedPencilSamples, by: max(0, updates.count - 1))
        var eraserSweepPoints: [CGPoint] = []
        for update in updates {
            let point = normalized(update.location(in: self))
            if tool != .eraser {
                if page.strokes.isEmpty { page.strokes.append(InkStroke(tool: tool, samples: [],
                    appearance: currentAppearance())) }
                if let template = heldShape {
                    // Only *-marked shapes (line, curve, polyline) snap, and
                    // only when Main Pen or Draw Shape has "Formen ausrichten" on.
                    let alignEnabled = (tool == .drawShape && penSettings.options(.shape).alignShapes) ||
                        (tool == .fineliner && penSettings.options(.main).alignShapes)
                    let maySnap = template.kind.supportsShapeSnapping && alignEnabled
                    let connectedLineStart: CGPoint? = template.kind == .line ? template.start : nil
                    var latched: CGPoint? = maySnap ? latchedSnap(to: point, radius: 21) : nil
                    if let candidate = latched, let other = connectedLineStart,
                       isAnchorBlockedByConnectedLine(candidate, connectedStart: other,
                                                      excludingCurrent: true) {
                        latched = nil
                    }
                    let anchor: CGPoint? = maySnap ? (latched ?? nearestShapeAnchor(to: point,
                        excludingCurrent: true, connectedLineStart: connectedLineStart)) : nil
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
                            let snapStep: CGFloat = tool == .highlighter ? (.pi / 2) : (.pi / 4)
                            shape.end = snappedLineEnd(from: template.start,
                                                       toward: candidate, touch: touch,
                                                       step: snapStep)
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
                        // Project into the oval's rotated local (u, v) frame so
                        // post-hold resizing preserves orientation cleanly.
                        let aspect = InkGeometry.pageAspect
                        let (rx, ry) = template.radialSemiAxes()
                        let cRot = cos(-template.rotation), sRot = sin(-template.rotation)
                        let hdx = holdPoint.x - template.start.x
                        let hdy = (holdPoint.y - template.start.y) * aspect
                        let hu = hdx * cRot - hdy * sRot
                        let hv = hdx * sRot + hdy * cRot
                        let nc = hu / rx, nn = hv / ry
                        let length = max(0.001, hypot(nc, nn))
                        let ux = abs(nc / length), uy = abs(nn / length)
                        let tdx = target.x - template.start.x
                        let tdy = (target.y - template.start.y) * aspect
                        let tu = tdx * cRot - tdy * sRot
                        let tv = tdx * sRot + tdy * cRot
                        let newRx = ux < 0.12 ? rx : max(0.002, abs(tu) / ux)
                        let newRy = uy < 0.12 ? ry : max(0.002, abs(tv) / uy)
                        shape.end = CGPoint(x: template.start.x + newRx,
                                            y: template.start.y + newRy / aspect)
                    case .polyline:
                        if !shape.vertices.isEmpty {
                            let last = shape.vertices.count - 1
                            let ownStart = shape.vertices[0]
                            let close = last >= 2 &&
                                hypot((point.x - ownStart.x) * pageFrame.width,
                                      (point.y - ownStart.y) * pageFrame.height) < 20
                            if close {
                                shape.vertices[last] = ownStart
                                angleSnapDirection = nil
                                reportSnap(ownStart)
                            } else if let anchor {
                                shape.vertices[last] = anchor
                                angleSnapDirection = nil
                            } else {
                                let candidate = CGPoint(x: template.vertices[last].x + delta.x,
                                                        y: template.vertices[last].y + delta.y)
                                if last >= 1 {
                                    shape.vertices[last] = snappedLineEnd(
                                        from: shape.vertices[last - 1],
                                        toward: candidate, touch: touch)
                                } else {
                                    shape.vertices[last] = candidate
                                }
                            }
                            shape.end = shape.vertices[last]
                        }
                    case .dynamicCurve, .dynamicElbow:
                        break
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
                // V88 (#14): Draw Shape never snaps or closes mid-stroke — snapping
                // occurs silently on lift only!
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
                let screenLoc = update.location(in: self)
                if let prevPt = lastPencilSpeedPoint, update.timestamp > lastPencilSpeedTime {
                    let dt = max(0.001, update.timestamp - lastPencilSpeedTime)
                    let instSpeed = hypot(screenLoc.x - prevPt.x, screenLoc.y - prevPt.y) / CGFloat(dt)
                    liveStrokeSpeedPtPerSec = liveStrokeSpeedPtPerSec * 0.72 + min(4000, instSpeed) * 0.28
                }
                lastPencilSpeedPoint = screenLoc
                lastPencilSpeedTime = update.timestamp
                // V91 (#6): Very slight speed-adaptive latency tuning — when drawing faster,
                // gently trim stabilization radius by up to 18% for crisp low-lag tracking.
                let speedFactor = max(0.0, min(1.0, (liveStrokeSpeedPtPerSec - 180.0) / 1400.0))
                let baseStab = effectiveStabilization(for: page.strokes[page.strokes.count - 1])
                let adjusted = Int((CGFloat(baseStab) * (1.0 - 0.18 * speedFactor)).rounded())
                if adjusted > 0 { stabilizeCurrentStroke(amount: adjusted) }
                if tool == .drawShape, update.timestamp - lastShapePreviewTime >= 0.09 {
                    lastShapePreviewTime = update.timestamp
                    let recognized = ShapeRecognition.recognize(
                        page.strokes[page.strokes.count - 1].samples, pageWidth: pageFrame.width)
                    // V88 (#14): Live Draw Shape preview without mid-stroke snapping or haptics.
                    previewShape = recognized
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
                eraserSweepPoints.append(contentsOf: erasePoints)
                lastEraserPoint = point
            }
        }
        if tool == .eraser {
            eraseAtPoints(eraserSweepPoints)
            if let last = updates.last { previewOverlay.location = last.location(in: self) }
        }
        let predictions = event?.predictedTouches(for: touch) ?? []
        performanceDiagnostics.increment(.predictedPencilSamples, by: predictions.count)
        predictedGhostSamples = tool == .eraser ? [] : speedAdaptivePredictedSamples(from: predictions)
        updatePredictedGhost()
        let predictionDirty = previousPrediction.isNull ? predictedGhostRect :
            predictedGhostRect.isNull ? previousPrediction :
            previousPrediction.union(predictedGhostRect)
        invalidateInk(predictionDirty)
        if tool != .eraser {
            // V88 (#9): Sync legacyLiveStroke BEFORE prepareLiveInkFrame so the
            // very first touch-down sample paints immediately on frame 0!
            syncLegacyLiveInk()
            prepareLiveInkFrame()
        }
        pencilKitProjection.invalidateLiveInk(predictionDirty)
        invalidateInkTail()
        updateHoverCursor() // The topmost Pencil shadow follows contact, too.
    }

    private func effectiveStabilization(for stroke: InkStroke) -> Int {
        let options = penSettings.options(activePenFamily)
        let stabilization = stroke.tool == .tape ? 90 : options.subtype.stabilization
        if stroke.tool == .fineliner &&
           (stroke.appearance.kind == "brush" || options.activeKind == "brush") {
            return min(60, stabilization)
        }
        if stroke.tool == .pencil {
            return min(60, stabilization)
        }
        return stabilization
    }

    /// 2× stabilization strength: 50% new equals 100% old (radius 12), and
    /// 100% new reaches 2× strength (radius 24).
    private func stabilizationRadius(for amount: Int) -> Int {
        guard amount > 0 else { return 0 }
        let effective = amount * 2
        if effective <= 100 { return min(12, 3 + effective / 10) }
        return min(24, 12 + (effective - 100) * 12 / 100)
    }

    private func stabilizeCurrentStroke(amount: Int) {
        guard let last = page.strokes.indices.last,
              liveRawSamples.count == page.strokes[last].samples.count,
              liveRawSamples.count >= 4 else { return }
        let count = liveRawSamples.count
        let effective = amount * 2
        let radius = stabilizationRadius(for: amount)
        guard radius > 0 else { return }
        let firstWeight = min(0.96, Double(effective) / 100 * 0.85)
        let secondWeight = min(0.92, 0.10 + Double(effective) * 0.004)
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
            return // Pencil jitter must not postpone the hold recognition.
        }
        holdTimer?.invalidate()
        holdPoint = nextPoint
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            guard let self, self.activePencil != nil, self.tool != .eraser,
                  self.tool != .lasso, self.tool != .tape, self.tool != .pencil,
                  self.penSettings.options(self.activePenFamily).drawAndHold,
                  let index = self.page.strokes.indices.last else { return }
            let samples = self.page.strokes[index].samples
            var shape: InkShape?
            if self.page.strokes[index].tool == .highlighter {
                // Highlighter Draw & Hold exclusively produces straight
                // editable lines with 90° snapping — never circles, ovals,
                // rectangles, or polygons.
                if let first = samples.first?.point, let last = samples.last?.point,
                   hypot((last.x - first.x) * self.pageFrame.width,
                         (last.y - first.y) * self.pageFrame.height) > 8 {
                    shape = self.snappingHighlighterLineToRightAngle(
                        InkShape(kind: .line, start: first, end: last))
                } else {
                    shape = nil
                }
            } else {
                let polygon = ShapeChains.contour(samples.map(\.point),
                                                  pageWidth: self.pageFrame.width)
                let fitted = ShapeRecognition.recognize(samples, pageWidth: self.pageFrame.width)
                // Four vertices including the closing point are a triangle. An
                // ellipse fit may have a low radial error on a soft triangle; its
                // strong corners must win. Rectangles retain their dedicated fit.
                let rawShape: InkShape?
                if let polygon, polygon.vertices.count == 4,
                   fitted?.kind != .circle && fitted?.kind != .ellipse {
                    rawShape = polygon
                } else { rawShape = fitted ?? polygon }
                shape = rawShape.map { ShapeRecognition.snapRightAngles($0, thresholdDegrees: 9) }
                // V95: Normal fineliner strokes never snap on touch-down. Only once
                // Draw & Hold converts the stroke into a geometric shape do we align
                // its endpoints with existing shape anchors (respecting connected lines).
                if var recognizedShape = shape,
                   self.page.strokes[index].tool == .fineliner,
                   self.penSettings.options(.main).alignShapes,
                   recognizedShape.kind.supportsShapeSnapping {
                    let existingAnchors: [CGPoint] = self.page.strokes.dropLast().flatMap { stroke -> [CGPoint] in
                        guard stroke.tool == .drawShape || stroke.tool == .fineliner,
                              let s = stroke.shape, s.kind.supportsShapeSnapping else { return [] }
                        return s.anchors()
                    }
                    let linePairs = self.existingStraightLinePairs(excludingCurrent: true)
                    recognizedShape = ShapeChains.snappingEndpoints(recognizedShape,
                        to: existingAnchors, pageWidth: self.pageFrame.width,
                        connectedLinePairs: linePairs)
                    shape = recognizedShape
                }
            }
            guard let shape else { return }
            self.heldShape = shape
            // V85 (#3): Pre-seed angleSnapDirection when a recognized line is
            // already snapped to a cardinal/45° angle so dragging immediately
            // afterward never emits a duplicate snap haptic!
            if shape.kind == .line {
                let ldx: CGFloat = shape.end.x - shape.start.x
                let ldy: CGFloat = (shape.end.y - shape.start.y) * InkGeometry.pageAspect
                let lineAngle: CGFloat = atan2(ldy, ldx)
                let step: CGFloat = self.page.strokes[index].tool == .highlighter ? (.pi / 2) : (.pi / 4)
                let dir = Int((lineAngle / step).rounded())
                let snapped: CGFloat = CGFloat(dir) * step
                let deltaAngle: CGFloat = lineAngle - snapped
                if abs(atan2(sin(deltaAngle), cos(deltaAngle))) < 0.02 {
                    self.angleSnapDirection = dir
                }
            }
            // V84: Keep "rounded" marker kind on straight highlighter lines so
            // they render with clean rounded-rectangle ends perpendicular to the line.
            self.page.strokes[index].setShape(shape)
            let dirty = self.dirtyRect(for: self.page.strokes[index], frame: self.pageFrame)
            self.invalidateInk(dirty)
            self.prepareLiveInkFrame()
            self.pencilKitProjection.invalidateLiveInk(dirty)
            let location = self.hoverOverlay.location
            self.emitCanvasSnapFeedback(at: location, pathCompleted: true, isPencil: true)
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
            pinchStartZoom = zoom
            pinchStartScale = max(0.001, gesture.scale)
            recognizerPinchCenter = gesture.location(in: self)
        case .changed:
            guard recognizerPinching else { return }
            let center = gesture.location(in: self)
            // UIScrollView compares the current recognizer scale with the
            // scale at touch-down; accumulating reset scales never reaches
            // the real maximum. Keep the absolute finger ratio.
            let ratio = max(0.2, min(20, gesture.scale / pinchStartScale))
            let pageX = (recognizerPinchCenter.x - canvasRect.midX - gesturePan.x) / zoom
            let pageY = (recognizerPinchCenter.y - canvasRect.midY - gesturePan.y) / zoom
            gestureZoom = min(effectiveMaximumZoom + 3,
                              max(0.5, pinchStartZoom * ratio))
            zoom = rubberBandZoom(gestureZoom)
            gesturePan = CGPoint(x: center.x - canvasRect.midX - pageX * zoom,
                                 y: center.y - canvasRect.midY - pageY * zoom)
            pan = rubberBand(gesturePan)
            recognizerPinchCenter = center
            panVelocity = .zero
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            if hoverActive { updateHoverCursor(updateLaser: false) }
            updateSelectionOverlay()
        case .ended, .cancelled, .failed:
            recognizerPinching = false
            gestureZoom = zoom
            gesturePan = pan
            if fingers.isEmpty {
                startSpring()
                updatePencilKitSurfaceGeometry()
            }
        default: break
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchBeganCallbacks)
                performanceDiagnostics.record(.touchBegan,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        stopSpring()
        // V99 (#7): Completely block all background canvas & tool touches while any large modal window is open.
        if hasActiveModalWindow { return }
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
                   !(!timerBar.isHidden && timerBar.frame.contains(location)) &&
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
                // V93: In Read-Only ("Nur lesen") mode, Pencil never draws, erases, or selects
                // — `FingerCanvasScrollView` handles Apple Pencil scrolling natively.
                if isReadOnlyMode || isSqueezeMoveDragging { continue }
                guard activePencil == nil, scrubOriginal == nil else { continue }
                if !squeezeRing.isHidden &&
                   squeezeRing.containsArcPoint(squeezeRing.convert(location, from: self)) {
                    // V88 (#2, #11): Absorb touches landing on the Squeeze radial arc.
                    continue
                }
                if editingTextStrokeID != nil {
                    if isPointInsideTextEditor(location) {
                        continue
                    }
                    let onControls = barContainer.frame.contains(location) ||
                        (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                        historyBar.frame.contains(location) ||
                        (!selectionBar.isHidden && selectionBar.frame.contains(location)) ||
                        (penPanel != nil && penBubble.frame.contains(location))
                    if !onControls {
                        // V92 Two-Step Tap-Outside: first tap outside `.textEdit` commits
                        // and transitions smoothly into `.textBoxEdit`!
                        commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
                        continue
                    }
                }
                if barContainer.frame.contains(location) ||
                   (!pagesSidebar.isHidden && pagesSidebar.frame.contains(location)) ||
                   (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                   historyBar.frame.contains(location) ||
                   (!timerBar.isHidden && timerBar.frame.contains(location)) ||
                   (!selectionBar.isHidden && selectionBar.frame.contains(location)) {
                    continue
                }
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
                // V87 (#2): Lasso gestures and active selection handles/bodies
                // also remain interactive outside the paper edge within canvasRect.
                let allowOffPageLasso = (tool == .lasso || !selectedIDs.isEmpty) &&
                    preparedTool == nil && canvasRect.contains(location)
                if !containsPage(location) && preparedTool != .laser && !allowOffPageLasso {
                    outsidePencilDown[touch] = location
                    continue
                }
                if preparedTool == .text {
                    let pt = normalized(location)
                    if let existingID = hitTextStroke(at: pt, among: page.strokes) {
                        returnToTextToolWhenCleared = isTextToolPinned
                        beginEditingTextStroke(withID: existingID, newlyCreated: false, tapScreenPoint: location)
                    } else {
                        createAndEditTextBox(at: location)
                    }
                    continue
                }
                if preparedTool == .note {
                    placeStickyNote(at: location)
                    continue
                }
                if preparedTool == .forms {
                    beginFormsShapeTouch(touch, at: location)
                    continue
                }
                if preparedTool == .table {
                    beginTableDrawTouch(touch, at: location)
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
                    // V99 (#10): Interactive table grips (resize / tap menu) & table line drag (move without shifting).
                    if beginTableInteraction(touch, at: location) {
                        continue
                    }
                    // Strict 3-mode rule: tapping an unselected note-owned
                    // shape only enters Edit Points when nothing is selected.
                    if selectedIDs.isEmpty,
                       let sheet = note(at: normalized(location)), !sheet.noteCollapsed,
                       let inkID = SelectionGeometry.hit(normalized(location),
                            strokes: nearbyStrokes(at: normalized(location), radiusInPoints: 10)
                                .filter { $0.noteParent == sheet.id && tappableNoteGeometry($0) },
                            radius: 10 / max(1, pageFrame.width), includePen: true) {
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
                // V95: Never snap normal freehand fineliner touch-downs onto
                // geometric shape endpoints; Draw & Hold aligns only once a
                // geometric shape is actually recognized.
                strokeStartSnap = nil
                // Joining a new stroke at an old endpoint is silent; only
                // dragging an endpoint INTO an anchor gives snap feedback.
                if fingerScrollView.isDecelerating {
                    fingerScrollView.setContentOffset(fingerScrollView.contentOffset,
                                                      animated: false)
                }
                activePencil = touch
                liveStrokeSpeedPtPerSec = 0
                lastPencilSpeedPoint = location
                lastPencilSpeedTime = touch.timestamp
                hoverGrainSequence &+= 1
                updateHistoryButtons()
                strokeStart = touch.timestamp
                angleSnapDirection = nil
                lastEraserPoint = nil
                eraserDirtyRegion = .null
                eraserWorkingStrokes.removeAll(keepingCapacity: true)
                clearPrecisionEraserHandoff()
                if !precisionEraserHiddenIDs.isEmpty {
                    precisionEraserHiddenIDs.removeAll(keepingCapacity: true)
                    precisionEraserActiveLayers.removeAll(keepingCapacity: true)
                    syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: false)
                }
                eraserCachedStrokeCount = tool == .eraser ? inkLayerCount : -1
                eraserNoteID = tool == .eraser ? note(at: normalized(location))?.id : nil
                if tool != .eraser {
                    var ink = InkStroke(tool: tool, samples: [],
                        appearance: currentAppearance())
                    if StickyNoteGeometry.canAttach(ink) {
                        let tip = normalized(location)
                        ink.noteParent = noteIndices.reversed().first(where: { index in
                            page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                                !page.strokes[index].noteCollapsed &&
                                StickyNoteGeometry.contains(tip, note: page.strokes[index])
                        }).map { page.strokes[$0].id }
                    }
                    page.strokes.append(ink)
                }
                // V88 (#9): Paint the very first ink sample BEFORE updating hover
                // cursor and skip synchronous Taptic prepare() on touch-down!
                previewOverlay.location = touch.location(in: self)
                drawPencil(touch, event: event)
                updateHoverCursor()
            } else if touch.type == .direct {
                guard activePencil == nil, scrubOriginal == nil else { continue }
                // A second finger cancels a direct shape drag and takes over
                // navigation rather than getting rejected by transformTouch.
                if let first = transformTouch, first.type == .direct {
                    finishSelectionTransform(cancelled: true)
                    if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
                    let firstPoint = first.location(in: self)
                    fingers[first] = firstPoint
                    fingerDown[first] = firstPoint
                    gesturePan = pan; gestureZoom = zoom
                    panVelocity = .zero
                }
                let location = touch.location(in: self)
                if isSqueezeMoveDragging { continue }
                if !squeezeRing.isHidden &&
                   squeezeRing.containsArcPoint(squeezeRing.convert(location, from: self)) {
                    continue
                }
                if barContainer.frame.contains(location) ||
                   (!pagesSidebar.isHidden && pagesSidebar.frame.contains(location)) ||
                   (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                   historyBar.frame.contains(location) ||
                   (!timerBar.isHidden && timerBar.frame.contains(location)) ||
                   (!selectionBar.isHidden && selectionBar.frame.contains(location)) {
                    continue
                }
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
                if beginTableInteraction(touch, at: location) {
                    continue
                }
                if startSelectionTransform(touch, at: location) {
                    schedulePasteHold(touch, point: location)
                    continue
                }
                if fingers.isEmpty {
                    gestureHadMultipleFingers = false
                    fingerScrollDidMove = false
                    gesturePan = pan; gestureZoom = zoom
                    panVelocity = .zero; panSampleTime = touch.timestamp
                }
                fingers[touch] = location
                if fingers.count >= 2 {
                    gestureHadMultipleFingers = true
                    if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
                }
                if fingers.count == 1 { schedulePasteHold(touch, point: location) }
                else { fingerHoldTimer?.invalidate() } // Pinch is never a long-press menu.
            }
        }
        resetPinchReference()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchMovedCallbacks)
                performanceDiagnostics.record(.touchMoved,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        for touch in touches {
            if touch === activeTableDrawTouch {
                updateTableDrawTouch(touch)
            } else if touch === activeTableTouch {
                updateTableInteraction(touch)
            } else if touch === transformTouch {
                let origin = selectionOverlay.screen(transformStart)
                let position = touch.location(in: self)
                if hypot(position.x - origin.x, position.y - origin.y) > 8 {
                    fingerHoldTimer?.invalidate()
                }
                updateSelectionTransform(touch)
            }
            else if touch === lassoTouch {
                if let first = lassoPoints.first {
                    if lassoMode == .rectangle {
                        let point = normalized(touch.location(in: self))
                        if hypot((point.x - first.x) * pageFrame.width,
                                 (point.y - first.y) * pageFrame.height) > 8 {
                            fingerHoldTimer?.invalidate()
                        }
                        lassoPoints = [first, CGPoint(x: point.x, y: first.y), point,
                                       CGPoint(x: first.x, y: point.y)]
                    } else {
                        let updates = event?.coalescedTouches(for: touch) ?? [touch]
                        for update in updates {
                            let point = normalized(update.location(in: self))
                            if hypot((point.x - first.x) * pageFrame.width,
                                     (point.y - first.y) * pageFrame.height) > 8 {
                                fingerHoldTimer?.invalidate()
                            }
                            if let last = lassoPoints.last,
                               hypot((point.x - last.x) * pageFrame.width,
                                     (point.y - last.y) * pageFrame.height) > 2 {
                                lassoPoints.append(point)
                            }
                        }
                    }
                    updateSelectionOverlay()
                }
            } else if touch === activeFormsTouch {
                updateFormsShapeTouch(touch, event: event)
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
        if positions.count >= 2 && (canvasPinch?.isEnabled != true) && !recognizerPinching {
            panVelocity = .zero
            let center = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                 y: (positions[0].y + positions[1].y) / 2)
            let distance = hypot(positions[0].x - positions[1].x, positions[0].y - positions[1].y)
            if pinchStartDistance <= 1 {
                pinchStartDistance = distance
                pinchStartZoom = fingerScrollView.superview != nil ? fingerScrollView.zoomScale : zoom
            }
            if let previous = lastPinchCenter, let previousDistance = lastPinchDistance,
               previousDistance > 1 {
                if fingerScrollView.superview != nil, pageSize.width > 0, pageSize.height > 0 {
                    // V91 (#40): When 2-finger pinch starts inside a Lasso selection,
                    // drive `fingerScrollView` directly so the paper, ink, and selection
                    // zoom together natively instead of scaling ONLY the bounding box!
                    let currentZoom = max(0.25, fingerScrollView.zoomScale)
                    let targetZoom = min(effectiveMaximumZoom,
                                         max(1.0, pinchStartZoom * distance / max(1, pinchStartDistance)))
                    let prevContentX = (previous.x - canvasRect.minX) + fingerScrollView.contentOffset.x
                    let prevContentY = (previous.y - canvasRect.minY) + fingerScrollView.contentOffset.y
                    let pageX = prevContentX / currentZoom
                    let pageY = prevContentY / currentZoom
                    let insets = zoomingFingerScrollViewInsets()
                    let desiredOffset = CGPoint(
                        x: pageX * targetZoom - (center.x - canvasRect.minX),
                        y: pageY * targetZoom - (center.y - canvasRect.minY))
                    let clampedOffset = clampedFingerOffset(desiredOffset, for: insets, zoomScale: targetZoom)
                    syncingFingerScrollView = true
                    fingerScrollView.zoomScale = targetZoom
                    fingerScrollView.contentInset = insets
                    fingerScrollView.contentOffset = clampedOffset
                    syncingFingerScrollView = false
                    needsFingerInsetSettle = true
                    adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
                } else {
                    gestureZoom = min(effectiveMaximumZoom + 3,
                                      max(0.5, pinchStartZoom * distance / max(1, pinchStartDistance)))
                    let displayedZoom = rubberBandZoom(gestureZoom)
                    let previousPageX = (previous.x - canvasRect.midX - gesturePan.x) / zoom
                    let previousPageY = (previous.y - canvasRect.midY - gesturePan.y) / zoom
                    gesturePan = CGPoint(x: center.x - canvasRect.midX - previousPageX * displayedZoom,
                                         y: center.y - canvasRect.midY - previousPageY * displayedZoom)
                    zoom = displayedZoom
                    pan = rubberBand(gesturePan)
                    updateLaserVisibleRegion()
                    invalidateInk(bounds)
                    if hoverActive { updateHoverCursor(updateLaser: false) }
                }
            }
            lastPinchCenter = center
            lastPinchDistance = distance
        } else if fingerScrollView.superview == nil, positions.count == 1,
                  !recognizerPinching, let touch = fingers.keys.first,
                  let before = oldFingers[touch], let after = fingers[touch] {
            let dx = after.x - before.x
            let dy = after.y - before.y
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
            if hoverActive { updateHoverCursor(updateLaser: false) }
        }
        if !selectedIDs.isEmpty { updateSelectionOverlay() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchEndedCallbacks)
                performanceDiagnostics.record(.touchEnded,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let endedActivePencil = activePencil.map { touches.contains($0) } ?? false
        let endedTool = tool
        let strokeID = page.strokes.last?.id
        finishTouches(touches, event: event, cancelled: false)
        if endedActivePencil {
            if endedTool == .eraser {
                let region = eraserDirtyRegion
                let previousStrokeCount = eraserCachedStrokeCount
                eraserDirtyRegion = .null
                eraserCachedStrokeCount = -1
                if !region.isNull {
                    rebuildStrokeIndex()
                    if pencilKitProjection.superview == nil,
                       !rebakeInkRegion(region, previousStrokeCount: previousStrokeCount) {
                        rebuildInkLayers()
                    }
                }
            } else if endedTool != .lasso {
                if let strokeID, let index = page.strokes.indices.last,
                   page.strokes[index].id == strokeID {
                    if !appendStrokeToIndex(page.strokes[index], at: index) {
                        rebuildStrokeIndex()
                    }
                    commitStrokeToCache(page.strokes[index])
                } else {
                    // Shape-chain joins and structural edits change more than
                    // one slot; retain the canonical repair for those cases.
                    rebuildStrokeIndex()
                    rebuildInkLayers()
                }
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchEndedCallbacks)
                performanceDiagnostics.record(.touchEnded,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let cancelledTool = tool
        let cancelledActivePencil = activePencil.map { touches.contains($0) } ?? false
        finishTouches(touches, event: event, cancelled: true)
        if cancelledActivePencil {
            syncPencilKitProjection(forceCommitted: true, preserveLiveDuringCommit: false)
        }
        if cancelledTool == .eraser {
            eraserDirtyRegion = .null
            eraserCachedStrokeCount = -1
        }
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
        // Once started on unobstructed paper, the laser may sweep freely across
        // the entire screen; LaserOverlay sits behind toolbars and popovers.
        if let previous = laserOverlay.marks[index].points.last,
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
            if touch === activeTableDrawTouch {
                endTableDrawTouch(touch, cancelled: cancelled)
                continue
            }
            if touch === activeTableTouch {
                endTableInteraction(touch, cancelled: cancelled)
                if touch === activePencil {
                    activePencil = nil
                    updateHistoryButtons()
                    updateHoverCursor()
                }
                fingerDown.removeValue(forKey: touch)
                fingers.removeValue(forKey: touch)
                continue
            }
            if touch === activeFormsTouch {
                endFormsShapeTouch(touch, cancelled: cancelled)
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
                pencilKitProjection.invalidateLiveInk(stalePrediction)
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
                pencilKitProjection.invalidateLiveInk(stalePrediction)
                heldShape = nil
                strokeStartSnap = nil
                lastSnapAnchor = nil
                lastFeedbackSnapAnchor = nil
                if tool != .eraser, page.strokes.last?.samples.isEmpty == true { page.strokes.removeLast() }
                if cancelled, let before = pendingHistoryBefore {
                    finishEraserPreview(cancelled: true)
                    page.strokes = before
                    pendingHistoryBefore = nil
                    // Eraser preview was staged only in eraserWorkingStrokes;
                    // the retained page backing still matches this snapshot.
                    invalidateInk(bounds)
                    angleSnapDirection = nil
                } else {
                    if tool == .eraser { finishEraserPreview(cancelled: false) }
                    recordCompletedGesture()
                    angleSnapDirection = nil
                }
                activePencil = nil
                liveStrokeSpeedPtPerSec = 0
                lastPencilSpeedPoint = nil
                lastPencilSpeedTime = 0
                liveRawSamples.removeAll(keepingCapacity: true)
                liveStrokeMaxNormalizedExtent = 0
                liveStrokeFarthestDelta = .zero
                updateHistoryButtons()
                lastEraserPoint = nil
                eraserNoteID = nil
                // Hover recognition may pause briefly during contact. Show a short
                // provisional cursor bridge on lift without ever sticking in place.
                if hasSeenPencilHover && !suppressHoverUntilLift {
                    hoverActive = true
                    hoverOverlay.location = touch.location(in: self)
                    hoverExpiry?.invalidate()
                    hoverExpiry = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                        self?.hoverActive = false
                        self?.updateHoverCursor()
                    }
                }
                updateHoverCursor() // Never fade the shadow between touch and hover.
                if let queued = queuedTool {
                    queuedTool = nil
                    select(queued.tool, pencilGesture: queued.pencil)
                } else if tool == .eraser && autoDeselectEraser && !cancelled {
                    switch previousToolBeforeEraser {
                    case .prepared(let previousPrepared):
                        if let button = preparedButtons.first(where: { $0.0 == previousPrepared })?.1 {
                            selectPrepared(previousPrepared, from: button, userInitiated: false)
                        } else {
                            select(lastNonEraserTool)
                        }
                    case .drawing(let previousDrawing):
                        select(previousDrawing)
                    case nil:
                        select(lastNonEraserTool)
                    }
                }
            }
            if touch === transformTouch {
                if !cancelled { updateSelectionTransform(touch) }
                finishSelectionTransform(cancelled: cancelled)
            } else if let start = fingerDown[touch],
                      activePencil == nil && !cancelled && !pasteMenuVisible &&
                      !gestureHadMultipleFingers && !fingerScrollDidMove &&
                      hypot(touch.location(in: self).x - start.x,
                            touch.location(in: self).y - start.y) < 8 {
                if containsPage(start) && selectedIDs.isEmpty,
                   let textHit = hitTextStroke(at: normalized(start), among: page.strokes) {
                    if preparedTool == .text {
                        beginEditingTextStroke(withID: textHit, newlyCreated: false, tapScreenPoint: start)
                    } else {
                        select(.lasso)
                        enterTextBoxEdit(for: textHit)
                    }
                } else if containsPage(start), let found = note(at: normalized(start)) {
                    if found.noteCollapsed { toggleNote(found.id) }
                    else {
                        let targetID = resolveNoteTapTarget(at: normalized(start), note: found,
                                                            hitRadiusPoints: 12)
                        select(.lasso)
                        if indexedStroke(withID: targetID)?.isText == true {
                            enterTextBoxEdit(for: targetID)
                        } else {
                            selectSingleStroke(targetID)
                            // V85 (#11 & #22): Tapping an unfolded Sticky Note or Image enters Resize mode!
                            if targetID == found.id || indexedStroke(withID: targetID)?.isImage == true {
                                performSelectionAction(.resize, feedback: false)
                            }
                        }
                    }
                } else if containsPage(start) {
                    if preparedTool == .note {
                        placeStickyNote(at: start)
                    } else if handleTapeTap(at: normalized(start)) {
                        if !selectedIDs.isEmpty { clearSelection() }
                    } else if !selectedIDs.isEmpty {
                        if textSelectionMode == .textBoxEdit, selectedIDs.count == 1,
                           let id = selectedIDs.first, selectionContains(normalized(start)) {
                            beginEditingTextStroke(withID: id, newlyCreated: false, tapScreenPoint: start)
                        } else if !selectionContains(normalized(start)) {
                            // When something is already selected, tapping outside it
                            // deselects cleanly instead of hijacking into another shape.
                            clearSelection()
                        }
                    } else {
                        // V85 (#14 & #22): Finger tap in ANY tool hits editable
                        // shapes (including protruding shapes of unfolded notes) or Images.
                        let tapNorm = normalized(start)
                        let outsideCandidates = nearbyStrokes(at: tapNorm, radiusInPoints: 12)
                            .filter { isVisibleForOutsideTap($0) }
                        let hit = SelectionGeometry.hitEditableShape(tapNorm,
                            strokes: outsideCandidates,
                            radius: 12 / max(1, pageFrame.width))
                        if let hit, let stroke = indexedStroke(withID: hit) {
                            _ = stroke
                            select(.lasso)
                            selectSingleStroke(hit)
                        } else if let imgHit = hitImageStroke(at: tapNorm, among: outsideCandidates) {
                            select(.lasso)
                            selectSingleStroke(imgHit)
                            performSelectionAction(.resize, feedback: false)
                        } else if let tableID = hitTableLine(at: start) {
                            selectTable(tableID)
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
        if fingerScrollView.superview != nil && needsFingerInsetSettle && fingers.isEmpty {
            settleFingerScrollViewInsets(animated: true)
        }
        restoreSelectionAfterNavigationIfSettled()
        if (releasedFinger || releasedPencil) && fingers.isEmpty && !recognizerPinching {
            gesturePan = pan
            gestureZoom = zoom
            startSpring()
            updatePencilKitSurfaceGeometry()
        }
    }

    private func resetPinchReference() {
        lastPinchCenter = nil
        lastPinchDistance = nil
        pinchStartDistance = 0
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
        // UIScrollView contentOffset stops when the far edge reaches the
        // viewport edge. Rubber-banding above this limit still gives the
        // familiar iOS overscroll bounce.
        return max(0, (dimension * zoom - viewport) / 2)
    }

    private func constrained(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(panLimit(pageSize.width, viewport: canvasRect.width),
                       max(-panLimit(pageSize.width, viewport: canvasRect.width), point.x)),
                y: min(panLimit(pageSize.height, viewport: canvasRect.height),
                       max(-panLimit(pageSize.height, viewport: canvasRect.height), point.y)))
    }

    private func rubberBandZoom(_ requested: CGFloat) -> CGFloat {
        if requested > effectiveMaximumZoom {
            let excess = requested - effectiveMaximumZoom
            let resistance: CGFloat = 0.34
            return effectiveMaximumZoom + resistance * excess / (resistance + excess)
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

    private func anchoredPan(at settledZoom: CGFloat) -> CGPoint? {
        guard let screen = springAnchorScreen, let page = springAnchorPage else { return nil }
        let desired = CGPoint(x: screen.x - canvasRect.midX - page.x * settledZoom,
                              y: screen.y - canvasRect.midY - page.y * settledZoom)
        let limitX = panLimit(pageSize.width, viewport: canvasRect.width)
        let limitY = panLimit(pageSize.height, viewport: canvasRect.height)
        return CGPoint(x: min(limitX, max(-limitX, desired.x)),
                       y: min(limitY, max(-limitY, desired.y)))
    }

    private func startSpring() {
        guard fingerScrollView.superview == nil else { return }
        let targetZoom = min(effectiveMaximumZoom, max(1, zoom))
        springFreezePanTarget = abs(targetZoom - zoom) > 0.0003
        if springFreezePanTarget {
            // Keep the point under the fingers fixed while the zoom settles.
            // UIScrollView does the same; using the old pan as the target made
            // the sheet jump to an unrelated place on release.
            let center = recognizerPinching ? recognizerPinchCenter :
                (lastPinchCenter ?? CGPoint(x: canvasRect.midX, y: canvasRect.midY))
            springAnchorScreen = center
            springAnchorPage = CGPoint(x: (center.x - canvasRect.midX - pan.x) / zoom,
                                       y: (center.y - canvasRect.midY - pan.y) / zoom)
            springPanTarget = anchoredPan(at: targetZoom) ?? restingPanTarget(at: targetZoom)
        } else {
            springAnchorScreen = nil
            springAnchorPage = nil
            springPanTarget = restingPanTarget(at: targetZoom)
        }
        let target = springPanTarget
        guard abs(targetZoom - zoom) > 0.0003 ||
              hypot(target.x - pan.x, target.y - pan.y) > 0.25 ||
              hypot(panVelocity.x, panVelocity.y) > 35 else {
            zoom = targetZoom
            pan = target
            rebuildInkLayersIfNeeded(includeStrokeCount: false)
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            return
        }
        spring?.invalidate()
        springLastTimestamp = 0
        spring = CADisplayLink(target: self, selector: #selector(springStep))
        spring?.preferredFramesPerSecond = 60
        spring?.add(to: .main, forMode: .common)
    }

    private func stopSpring() {
        spring?.invalidate()
        spring = nil
        panVelocity = .zero
        cancelInkTileBake()
    }

    @objc private func springStep() {
        guard fingerScrollView.superview == nil else { stopSpring(); return }
        // UIScrollView's normal deceleration is a per-millisecond exponential
        // decay (about 0.998/ms). Integrate it with the real frame delta so
        // inertia feels the same at 60 and 120 Hz instead of stopping early.
        let now = spring?.timestamp ?? CACurrentMediaTime()
        let dt: CFTimeInterval
        if springLastTimestamp == 0 {
            dt = 1.0 / 60.0
        } else {
            let elapsed = now - springLastTimestamp
            dt = min(1.0 / 30.0, max(1.0 / 240.0, elapsed))
        }
        springLastTimestamp = now
        let targetZoom = min(effectiveMaximumZoom, max(1, zoom))
        zoom += (targetZoom - zoom) * 0.12
        let target: CGPoint
        if springFreezePanTarget, let anchored = anchoredPan(at: zoom) {
            // Follow the pinch anchor during the zoom animation instead of
            // interpolating two unrelated offsets. No visible position jump.
            springPanTarget = anchored
            panVelocity = .zero
            pan.x += (anchored.x - pan.x) * 0.35
            pan.y += (anchored.y - pan.y) * 0.35
            target = anchored
        } else {
            if hypot(panVelocity.x, panVelocity.y) > 8 {
                pan = rubberBand(CGPoint(x: pan.x + panVelocity.x * CGFloat(dt),
                                         y: pan.y + panVelocity.y * CGFloat(dt)))
                let decay = CGFloat(pow(0.998, dt * 1000))
                panVelocity.x *= decay
                panVelocity.y *= decay
            } else { panVelocity = .zero }
            springPanTarget = restingPanTarget(at: targetZoom)
            pan.x += (springPanTarget.x - pan.x) * 0.12
            pan.y += (springPanTarget.y - pan.y) * 0.12
            target = springPanTarget
        }
        if abs(targetZoom - zoom) < 0.0003 &&
           hypot(target.x - pan.x, target.y - pan.y) < 0.25 &&
           hypot(panVelocity.x, panVelocity.y) < 8 {
            zoom = targetZoom
            pan = target
            stopSpring()
            rebuildInkLayersIfNeeded(includeStrokeCount: false)
            updatePencilKitSurfaceGeometry()
        }
        updateLaserVisibleRegion()
        invalidateInk(bounds)
        if hoverActive { updateHoverCursor(updateLaser: false) }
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
        // V97 (#16): Clear selection handle hover enlargement immediately when Pencil leaves.
        if selectionOverlay.hoveredHandleIndex != nil ||
           selectionOverlay.hoveredPlusIndex != nil ||
           selectionOverlay.hoveredRotationHandle {
            selectionOverlay.hoveredHandleIndex = nil
            selectionOverlay.hoveredPlusIndex = nil
            selectionOverlay.hoveredRotationHandle = false
            selectionOverlay.setNeedsDisplay()
        }
        // Keep the last real Pencil pose. Never teleport its shadow to .zero.
    }

    private func updateHoverCursor(updateLaser: Bool = true) {
        let position = hoverOverlay.location
        let previewPosition = activePencil != nil && tool == .eraser
            ? previewOverlay.location : position
        let overSqueezeBar = !squeezeRing.isHidden && squeezeRing.alpha > 0.01 &&
            squeezeRing.containsArcPoint(squeezeRing.convert(position, from: self), tolerance: 8)
        let overArrowheadBar = arrowheadBarPopover.map { !$0.isHidden && $0.frame.contains(position) } ?? false
        let overTimerBar = !timerBar.isHidden && timerBar.frame.contains(position)
        let overControls = (preparedPanelKind != nil && preparedPanel.frame.contains(position)) ||
            barContainer.frame.contains(position) ||
            (!floatingBar.isHidden && floatingBar.frame.contains(position)) ||
            historyBar.frame.contains(position) ||
            overTimerBar ||
            (openPopover != nil && popover.frame.contains(position)) ||
            (penPanel != nil && penBubble.frame.contains(position)) ||
            overArrowheadBar ||
            overSqueezeBar
        let modalOpen = hasActiveModalWindow
        let anyWindowOpen = modalOpen || penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
            arrowheadBarPopover != nil
        let suppressPreview = isReadOnlyMode || isSqueezeMoveDragging || suppressHoverUntilLift || anyWindowOpen || draggingFloating ||
            pencilOnAccessory || overControls || (shadowContact && activePencil == nil)
        // V97 (#16) & V100 (#12): Instant non-animated hover enlargement of Resize, Edit Points, "+", Rotation, and Table Resize controls.
        var newHoveredHandle: Int? = nil
        var newHoveredPlus: Int? = nil
        var newHoveredRotate = false
        var newHoveredTableBoxHandle: Int? = nil
        var newHoveredTableDot: Int? = nil
        var newHoveredTableAddCol = false
        var newHoveredTableAddRow = false
        if hoverActive && activePencil == nil && !overControls && !anyWindowOpen &&
           !selectedIDs.isEmpty && !selectionOverlay.isHidden && !selectionOverlay.manipulating {
            if selectionOverlay.tableMode, let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
                switch hitTableResizeControl(at: position, for: td, reach: 17) {
                case .addColumn: newHoveredTableAddCol = true
                case .addRow: newHoveredTableAddRow = true
                case .dividerDot(let dotIdx): newHoveredTableDot = dotIdx
                case .boxHandle(let handleIdx): newHoveredTableBoxHandle = handleIdx
                case .none: break
                }
            } else if let rotPt = selectionOverlay.rotationHandle(),
               hypot(rotPt.x - position.x, rotPt.y - position.y) < 22 {
                newHoveredRotate = true
            } else {
                let handles: [CGPoint]
                let visibleIndices: [Int]
                if selectionResize {
                    handles = selectionOverlay.resizeHandles()
                    visibleIndices = selectionOverlay.visibleResizeHandleIndices()
                } else {
                    handles = selectionOverlay.shapeHandles.map { selectionOverlay.screen($0) }
                    visibleIndices = Array(handles.indices)
                }
                var bestDist: CGFloat = 18
                for idx in visibleIndices where handles.indices.contains(idx) {
                    let d = hypot(handles[idx].x - position.x, handles[idx].y - position.y)
                    if d < bestDist {
                        bestDist = d
                        newHoveredHandle = idx
                    }
                }
                if newHoveredHandle == nil && selectionOverlay.dynamicCurveMode {
                    var bestPlusDist: CGFloat = 16
                    for (k, ptNorm) in selectionOverlay.dynamicPlusHandles.enumerated() {
                        let sPt = selectionOverlay.screen(ptNorm)
                        let d = hypot(sPt.x - position.x, sPt.y - position.y)
                        if d < bestPlusDist {
                            bestPlusDist = d
                            newHoveredPlus = k
                        }
                    }
                }
            }
        }
        if selectionOverlay.hoveredHandleIndex != newHoveredHandle ||
           selectionOverlay.hoveredPlusIndex != newHoveredPlus ||
           selectionOverlay.hoveredRotationHandle != newHoveredRotate ||
           selectionOverlay.hoveredTableBoxHandleIndex != newHoveredTableBoxHandle ||
           selectionOverlay.hoveredTableDotIndex != newHoveredTableDot ||
           selectionOverlay.hoveredTableAddColumn != newHoveredTableAddCol ||
           selectionOverlay.hoveredTableAddRow != newHoveredTableAddRow {
            selectionOverlay.hoveredHandleIndex = newHoveredHandle
            selectionOverlay.hoveredPlusIndex = newHoveredPlus
            selectionOverlay.hoveredRotationHandle = newHoveredRotate
            selectionOverlay.hoveredTableBoxHandleIndex = newHoveredTableBoxHandle
            selectionOverlay.hoveredTableDotIndex = newHoveredTableDot
            selectionOverlay.hoveredTableAddColumn = newHoveredTableAddCol
            selectionOverlay.hoveredTableAddRow = newHoveredTableAddRow
            selectionOverlay.setNeedsDisplay()
        }
        laserOverlay.pointMode = laserPointMode
        if updateLaser { updateLaserVisibleRegion() }
        let laserBlocked = isReadOnlyMode || isSqueezeMoveDragging || suppressHoverUntilLift || anyWindowOpen || draggingFloating ||
            pencilOnAccessory || overSqueezeBar || !laserPositionIsAllowed(position)
        let newLaserHover: CGPoint? = !laserBlocked && preparedTool == .laser &&
            hoverActive && laserTouch == nil ? position : nil
        let laserNeedsRedraw = laserOverlay.hover != newLaserHover ||
            !laserOverlay.marks.isEmpty || laserOverlay.contact != nil
        laserOverlay.hover = newLaserHover
        // The mark opacity is independent of the live cursor and shadow.
        if laserNeedsRedraw { laserOverlay.setNeedsDisplay() }
        // V100 (#2): Show ballpoint-style hover dot in Forms tool for "Beides" (.mixed),
        // "Runde Linien" (.roundLines), and "Eckige Linien" (.angularLines)!
        let formsPrefs = FormsToolPreferences.shared
        let formsHoverDot = preparedTool == .forms &&
            (formsPrefs.selectedSubTool == .mixed ||
             formsPrefs.selectedSubTool == .roundLines ||
             formsPrefs.selectedSubTool == .angularLines)
        let showPreview = ((preparedTool == nil && tool != .lasso) || formsHoverDot) &&
            !suppressPreview && containsPage(previewPosition) &&
            (activePencil != nil && tool == .eraser || hoverActive && activePencil == nil)
        if showPreview {
            previewOverlay.location = previewPosition
            previewOverlay.paper = pageFrame.intersection(canvasRect)
            previewOverlay.fullPage = pageFrame
            if formsHoverDot {
                previewOverlay.tool = .fineliner
                previewOverlay.fountainNib = false
                previewOverlay.brushNib = false
                previewOverlay.markerRectangular = false
                previewOverlay.inkDiameter = max(1.0, pageFrame.width * CGFloat(formsPrefs.widthMM) / 148.0)
                previewOverlay.inkColor = PenPalette.color(formsPrefs.colorHex)
                previewOverlay.eraserOverdrawTables = []
                previewOverlay.isTouching = false
            } else {
                previewOverlay.tool = tool
                previewOverlay.inkDiameter = inkWidth
                let mainOptions = penSettings.options(.main)
                // V99 (#6): Dashed/dotted Fountain & Brush behave as Fineliner (round hover dot).
                let mainIsDashedOrDotted = mainOptions.patterns[mainOptions.activeSize] != .solid
                previewOverlay.fountainNib = tool == .fineliner && mainOptions.activeKind == "fountain" && !mainIsDashedOrDotted
                previewOverlay.brushNib = tool == .fineliner && mainOptions.activeKind == "brush" && !mainIsDashedOrDotted
                previewOverlay.brushPressure = mainOptions.subtype.pressure
                previewOverlay.brushForce = brushHoverForce
                previewOverlay.fountainRounding = mainOptions.subtype.rounding
                previewOverlay.fountainPressure = mainOptions.subtype.pressure
                previewOverlay.fountainForce = fountainHoverForce
                previewOverlay.fountainRoll = mainOptions.subtype.fountainRotation ? -currentNibRoll : 0
                previewOverlay.fountainSharpness = mainOptions.subtype.sharpness
                previewOverlay.pencilAltitude = hoverOverlay.altitude
                previewOverlay.pencilAzimuth = hoverOverlay.azimuth
                previewOverlay.grainSeed = UInt64(bitPattern: Int64(hoverGrainSequence))
                previewOverlay.grainZoom = zoom
                previewOverlay.markerRectangular = tool == .highlighter &&
                    penSettings.options(.marker).activeKind == "rounded"
                let rotationFamily: PenFamily = tool == .tape ? .tape : .marker
                let rotateNib: Bool = penSettings.options(rotationFamily).reactToRotation
                let baseRoll: CGFloat = previewOverlay.markerRectangular ? .pi / 2 : 0
                previewOverlay.nibRoll = (rotateNib ? -currentNibRoll : 0) + baseRoll
                let palette = penSettings.options(activePenFamily)
                let selectedHex = palette.colors[palette.activeColor]
                previewOverlay.inkColor = PenPalette.color(selectedHex)
                previewOverlay.eraserDiameter = 2 * eraserRadius
                // V85 (#17): Never visually clip or occlude the eraser around Sticky
                // Note edges; eraseAtPoints still preserves strict note/paper scoping!
                previewOverlay.eraserNoteClip = nil
                previewOverlay.eraserOcclusions = []
                // V100 (#12): Draw table lines over the eraser hover/active cursor so
                // the eraser cleanly glides UNDERNEATH table lines (O(tables) via tableIndices)!
                previewOverlay.eraserOverdrawTables = (tool == .eraser) ? activePageTables() : []
                previewOverlay.isTouching = activePencil != nil && tool == .eraser
            }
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
        let allowBarHover = hoverActive && activePencil == nil && !modalOpen
        let lassoHovered = allowBarHover && lassoButton.frame.contains(toolbarPoint)
        let penHovered = allowBarHover && penButton.frame.contains(toolbarPoint)
        let eraserHovered = allowBarHover && eraserButton.frame.contains(toolbarPoint)
        let enteringTool = lassoHovered && !lassoButton.isPencilHovered ||
                           penHovered && !penButton.isPencilHovered ||
                           eraserHovered && !eraserButton.isPencilHovered
        lassoButton.isPencilHovered = lassoHovered
        for (_, button) in preparedButtons {
            button.isPencilHovered = allowBarHover &&
                button.convert(button.bounds, to: self).contains(position)
        }
        for (_, button) in bar2UtilityButtons {
            let nowHovered = allowBarHover &&
                button.convert(button.bounds, to: self).contains(position)
            // V98 (#12): Emit crisp Pencil alignment haptic on hover entry for Bar 2 utility buttons.
            if nowHovered && !button.isPencilHovered, #available(iOS 17.5, *) {
                let pt = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self)
                canvasFeedback.alignmentOccurred(at: pt)
            }
            button.isPencilHovered = nowHovered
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
                            (noteLassoRow, .lasso),
                            (imageLassoRow, .lasso),
                            (textLassoRow, .lasso)] + extraRows {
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
        textDock.hover(at: textDock.convert(position, from: self),
                       active: hoverActive && !shadowContact && !textDock.isHidden)
        formsDock.hover(at: formsDock.convert(position, from: self),
                        active: hoverActive && !shadowContact && !formsDock.isHidden)
        if !squeezeRing.isHidden && !isSqueezeMoveDragging {
            squeezeRing.updateHover(at: squeezeRing.convert(position, from: self),
                                    active: hoverActive && !shadowContact)
        }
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
    private func currentSqueezeTool() -> SqueezeTool {
        if let prepared = preparedTool {
            switch prepared {
            case .text: return .text
            case .stickers: return .stickers
            case .images: return .images
            case .forms: return .forms
            case .note: return .note
            case .laser: return .laser
            case .table: return .table
            }
        }
        switch tool {
        case .lasso: return .lasso
        case .fineliner: return .mainPen
        case .highlighter: return .highlighter
        case .pencil: return .pencil
        case .tape: return .tape
        case .drawShape: return .drawShape
        case .eraser: return .eraser
        }
    }

    private func squeezeFeedback(pencil: Bool) {
        if pencil, #available(iOS 17.5, *) {
            let pt = squeezeRing.convert(CGPoint(x: squeezeRing.bounds.midX,
                                                 y: squeezeRing.bounds.midY), to: self)
            canvasFeedback.alignmentOccurred(at: pt)
        } else {
            legacyFeedback.selectionChanged()
        }
    }

    private func syncSqueezeRingState() {
        let family = activePenFamily
        squeezeRing.selectedTool = currentSqueezeTool()
        squeezeRing.isTimerActive = isTimerBarVisible
        squeezeRing.updateToolContext(
            penFamily: family,
            penOptions: penSettings.options(family),
            noteColorIndex: noteDock.selectedIndex,
            laserPointMode: laserPointMode,
            lassoBoxMode: lassoMode == .rectangle,
            mainPenKind: penSettings.options(.main).activeKind,
            eraserSizeIndex: eraserSizeIndex,
            undoCount: undoStack.count,
            redoCount: redoStack.count)
    }

    // MARK: - V96 (#8): Squeeze Bar Circular Undo/Redo History Scrubbing

    private func beginSqueezeHistoryScrub(isRedo: Bool) {
        guard activePencil == nil, scrubOriginal == nil else { return }
        guard !undoStack.isEmpty || !redoStack.isEmpty else { return }
        closePopover()
        clearSelection()
        squeezeScrubOriginal = page.strokes
        squeezeScrubRedoMode = isRedo
        squeezeScrubStep = 0
        if #available(iOS 17.5, *) { canvasFeedback.prepare() }
        legacyFeedback.prepare()
    }

    private func updateSqueezeHistoryScrub(step: Int, isRedo: Bool) {
        guard let original = squeezeScrubOriginal else { return }
        let stack = isRedo ? redoStack : undoStack
        let clamped = max(0, min(stack.count, step))
        let previousSigned = squeezeScrubRedoMode ? squeezeScrubStep : -squeezeScrubStep
        let newSigned = isRedo ? clamped : -clamped
        guard newSigned != previousSigned else { return }
        squeezeScrubStep = clamped
        squeezeScrubRedoMode = isRedo
        let previousPage = page.strokes
        if clamped == 0 {
            page.strokes = original
        } else {
            page.strokes = isRedo
                ? redoStack[redoStack.count - clamped].after
                : undoStack[undoStack.count - clamped].before
        }
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: previousPage, to: page.strokes) {
            let dirty = changedRegion(before: previousPage, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: previousPage.count) {
                rebuildInkLayers()
            }
        }
        let delta = newSigned > previousSigned ? 1 : -1
        for _ in stride(from: previousSigned + delta, through: newSigned, by: delta) {
            squeezeFeedback(pencil: true)
        }
    }

    private func endSqueezeHistoryScrub(cancelled: Bool) {
        guard let original = squeezeScrubOriginal else { return }
        let steps = cancelled ? 0 : squeezeScrubStep
        let isRedo = squeezeScrubRedoMode
        let displayedPage = page.strokes
        page.strokes = original
        rebuildStrokeIndex()
        if displayedPage != original {
            if !syncPencilKitDiff(from: displayedPage, to: original) {
                let dirty = changedRegion(before: displayedPage, after: original)
                if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: displayedPage.count) {
                    rebuildInkLayers()
                }
            }
        }
        squeezeScrubOriginal = nil
        squeezeScrubStep = 0
        if steps > 0 {
            if isRedo { performRedo(steps: steps) }
            else { performUndo(steps: steps) }
        }
        updateHistoryButtons()
        syncSqueezeRingState()
    }

    private func activatePreparedFromSqueeze(_ kind: PreparedTool) {
        guard let button = preparedButtons.first(where: { $0.0 == kind })?.1 else { return }
        if preparedTool != kind {
            selectPrepared(kind, from: button, userInitiated: true)
        } else if kind == .images || kind == .stickers {
            showPreparedPanel(kind)
        }
    }

    /// V95 (#4) & V96 (#11): Keep the entire visible Squeeze Bar (and open outer bar) inside
    /// the active workspace while letting the visible arc travel all the way to every edge.
    private func clampSqueezeRingToWindowBounds(animated: Bool) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let localArc = squeezeRing.visibleArcBoundingBox(includeOuterBar: squeezeRing.isOuterBarVisible)
        let allowed = CGRect(x: workspaceLeft + 2, y: 2,
                             width: max(1, workspaceWidth - 4),
                             height: max(1, bounds.height - 4))
        let origin = squeezeRing.frame.origin
        let visibleInSelf = localArc.offsetBy(dx: origin.x, dy: origin.y)
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if visibleInSelf.minX < allowed.minX {
            dx = allowed.minX - visibleInSelf.minX
        } else if visibleInSelf.maxX > allowed.maxX {
            dx = allowed.maxX - visibleInSelf.maxX
        }
        if visibleInSelf.minY < allowed.minY {
            dy = allowed.minY - visibleInSelf.minY
        } else if visibleInSelf.maxY > allowed.maxY {
            dy = allowed.maxY - visibleInSelf.maxY
        }
        guard abs(dx) > 0.25 || abs(dy) > 0.25 else { return }
        let targetCenter = CGPoint(x: squeezeRing.center.x + dx, y: squeezeRing.center.y + dy)
        if animated && !squeezeRing.isHidden && squeezeRing.alpha > 0.01 {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.center = targetCenter
            }
        } else {
            squeezeRing.center = targetCenter
        }
    }

    private func positionSqueezeRing(at point: CGPoint) {
        // Large enough container so inner arc + right extension + outer arc never clip
        // while edge clamping uses ONLY the visible arc's tight bounding box (Req #4).
        let radius: CGFloat = 280
        squeezeRing.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        squeezeRing.center = point
        clampSqueezeRingToWindowBounds(animated: false)
    }

    private func positionSqueezeRingWithMoveButton(at releasePoint: CGPoint) {
        let radius: CGFloat = 280
        squeezeRing.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        let offset = squeezeRing.moveButtonOffsetFromCenter()
        squeezeRing.center = CGPoint(x: releasePoint.x - offset.x, y: releasePoint.y - offset.y)
        clampSqueezeRingToWindowBounds(animated: false)
    }

    private func panCanvasForSqueezeMove(delta: CGPoint) {
        guard pageSize.width > 0, canvasRect.width > 0 else { return }
        // V95 (#3): Page pans noticeably faster than the Move drag gesture (1.75×).
        let speedMultiplier: CGFloat = 1.75
        let currentZoom = fingerScrollView.zoomScale
        let desired = CGPoint(
            x: fingerScrollView.contentOffset.x - delta.x * speedMultiplier,
            y: fingerScrollView.contentOffset.y - delta.y * speedMultiplier)
        let clamped = clampedFingerOffset(desired, for: fingerScrollView.contentInset,
                                          zoomScale: currentZoom)
        syncingFingerScrollView = true
        fingerScrollView.contentOffset = clamped
        syncingFingerScrollView = false
        adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
    }

    private func dismissSqueezeMoveHint() {
        squeezeMoveHintDismiss?.cancel()
        squeezeMoveHintDismiss = nil
        squeezeMoveHintView?.removeFromSuperview()
        squeezeMoveHintView = nil
    }

    /// V95 (#3): Red warning speech bubble matching the Pipette warning design
    /// (PenPaletteViewController.showPipetteWarning), placed above or below whichever fits better.
    private func showSqueezeMoveHint(from sourceView: UIView) {
        guard let host = window else { return }
        dismissSqueezeMoveHint()

        let source = sourceView.convert(sourceView.bounds, to: host)
        let bubbleWidth: CGFloat = 276
        let bodyHeight: CGFloat = 54
        let tailHeight: CGFloat = 9
        let totalHeight = bodyHeight + tailHeight
        let margin: CGFloat = 10

        let safeTop = host.safeAreaInsets.top + margin
        let safeBottom = host.bounds.maxY - host.safeAreaInsets.bottom - margin
        let spaceBelow = safeBottom - (source.maxY + 6)
        let spaceAbove = (source.minY - 6) - safeTop
        let placeBelow = spaceBelow >= totalHeight && (spaceBelow >= spaceAbove || spaceAbove < totalHeight)

        let rawX = source.midX - bubbleWidth / 2
        let clampedX = min(max(margin, rawX), max(margin, host.bounds.width - bubbleWidth - margin))
        let bubbleY: CGFloat
        if placeBelow {
            bubbleY = min(safeBottom - totalHeight, source.maxY + 6)
        } else {
            bubbleY = max(safeTop, source.minY - totalHeight - 6)
        }

        let container = UIView(frame: CGRect(x: clampedX, y: bubbleY,
                                             width: bubbleWidth, height: totalHeight))
        container.isUserInteractionEnabled = false

        let tipX = min(max(18, source.midX - clampedX), bubbleWidth - 18)
        let tail = CAShapeLayer()
        let path = UIBezierPath()
        if placeBelow {
            path.move(to: CGPoint(x: tipX, y: 0))
            path.addLine(to: CGPoint(x: tipX - 10, y: tailHeight + 1))
            path.addLine(to: CGPoint(x: tipX + 10, y: tailHeight + 1))
        } else {
            path.move(to: CGPoint(x: tipX, y: totalHeight))
            path.addLine(to: CGPoint(x: tipX - 10, y: bodyHeight - 1))
            path.addLine(to: CGPoint(x: tipX + 10, y: bodyHeight - 1))
        }
        path.close()
        tail.path = path.cgPath
        tail.fillColor = UIColor.systemRed.cgColor
        container.layer.addSublayer(tail)

        let bodyY: CGFloat = placeBelow ? tailHeight : 0
        let body = UIView(frame: CGRect(x: 0, y: bodyY, width: bubbleWidth, height: bodyHeight))
        body.backgroundColor = .systemRed
        body.layer.cornerRadius = 9
        body.clipsToBounds = true
        container.addSubview(body)

        let label = UILabel(frame: body.bounds.insetBy(dx: 10, dy: 4))
        label.text = "Halte mich gedrückt und ziehe mich, um die Seite zu verschieben"
        label.font = AppTheme.futuraDemi(12)
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        body.addSubview(label)

        container.alpha = 0
        container.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        host.addSubview(container)
        squeezeMoveHintView = container
        UIView.animate(withDuration: 0.18) {
            container.alpha = 1
            container.transform = .identity
        }
        let dismiss = DispatchWorkItem { [weak self, weak container] in
            guard let container else { return }
            UIView.animate(withDuration: 0.22, animations: {
                container.alpha = 0
                container.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            }, completion: { _ in
                container.removeFromSuperview()
                if self?.squeezeMoveHintView === container { self?.squeezeMoveHintView = nil }
            })
        }
        squeezeMoveHintDismiss = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: dismiss)
    }

    private func hideSqueezeRing() {
        dismissSqueezeMoveHint()
        isSqueezeMoveDragging = false
        guard !squeezeRing.isHidden else { return }
        squeezeRing.resetButtonStates()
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
        // V99 (#7): Never open or interact with the Squeeze Bar while a large modal window is open.
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard UIPencilInteraction.preferredSqueezeAction == .showContextualPalette else { return }
        if squeeze.phase == .began { squeezeArmed = true }
        else if squeeze.phase == .ended {
            if squeezeArmed { squeezeArmed = false; return }
        } else { return }
        if !squeezeRing.isHidden { hideSqueezeRing(); return }
        let location = squeeze.hoverPose?.location ??
            (hasSeenPencilHover ? hoverOverlay.location : CGPoint(x: bounds.midX, y: bounds.midY))
        syncSqueezeRingState()
        squeezeRing.direction = hoverOverlay.azimuth
        squeezeRing.resetButtonStates()
        positionSqueezeRing(at: location)
        squeezeRing.setNeedsLayout()
        squeezeRing.layoutIfNeeded()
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
private final class TouchBlockingBarView: UIView {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

private final class HistoryBarView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
        if let hit = super.hitTest(point, with: event), hit !== self { return hit }
        // Route taps near the outer margins of the compact history pill directly
        // to Undo (left half) or Redo (right half) while collapsed.
        let buttons = subviews.compactMap { $0 as? HistoryButton }.filter { !$0.isHidden }
        if let closest = buttons.min(by: {
            abs(point.x - $0.frame.midX) < abs(point.x - $1.frame.midX)
        }) {
            return closest
        }
        return self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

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
        glyph.frame = CGRect(x: (bounds.width - 28) / 2,
                             y: (bounds.height - 28) / 2, width: 28, height: 28)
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
/// Finger pan/pinch is handled entirely by UIKit's UIScrollView. Pencil and
/// explicit modal interactions pass straight through to NotebookView.
private final class FingerCanvasScrollView: UIScrollView {
    var shouldPassThroughAllTouches = false
    var shouldBlockFingerNavigation = false
    var allowsPencilScrolling = false
    var shouldClaimDirectTouchAtPoint: ((CGPoint) -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer ||
           gestureRecognizer === pinchGestureRecognizer {
            if shouldPassThroughAllTouches || shouldBlockFingerNavigation { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if shouldPassThroughAllTouches || shouldBlockFingerNavigation { return nil }
        if !allowsPencilScrolling, let touches = event?.allTouches,
           touches.contains(where: { $0.type == .pencil }) { return nil }
        // V91 (#40): Never swallow a 2-finger pinch inside a Lasso selection —
        // let UIScrollView handle native 2-finger zoom directly!
        let activeDirectCount = event?.allTouches?.filter {
            $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled
        }.count ?? 0
        if activeDirectCount < 2,
           let shouldClaim = shouldClaimDirectTouchAtPoint, shouldClaim(point) { return nil }
        return super.hitTest(point, with: event)
    }

    /// `hitTest` cannot always see the touch that is currently being routed.
    /// Forwarding Pencil touches explicitly guarantees that writing never dies
    /// just because this transparent navigation layer owns the finger gestures.
    private func splitTouches(_ touches: Set<UITouch>) -> (pencil: Set<UITouch>, fingers: Set<UITouch>) {
        let pencil = Set(touches.filter { $0.type == .pencil })
        return (pencil, touches.subtracting(pencil))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesBegan(touches, with: event); return }
        let parts = splitTouches(touches)
        if !parts.pencil.isEmpty { next?.touchesBegan(parts.pencil, with: event) }
        if !parts.fingers.isEmpty { super.touchesBegan(parts.fingers, with: event) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesMoved(touches, with: event); return }
        let parts = splitTouches(touches)
        if !parts.pencil.isEmpty { next?.touchesMoved(parts.pencil, with: event) }
        if !parts.fingers.isEmpty { super.touchesMoved(parts.fingers, with: event) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesEnded(touches, with: event); return }
        let parts = splitTouches(touches)
        if !parts.pencil.isEmpty { next?.touchesEnded(parts.pencil, with: event) }
        if !parts.fingers.isEmpty { super.touchesEnded(parts.fingers, with: event) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesCancelled(touches, with: event); return }
        let parts = splitTouches(touches)
        if !parts.pencil.isEmpty { next?.touchesCancelled(parts.pencil, with: event) }
        if !parts.fingers.isEmpty { super.touchesCancelled(parts.fingers, with: event) }
    }
}

private final class ToolPreviewOverlay: UIView {
    var location: CGPoint = .zero
    var paper: CGRect = .zero
    var fullPage: CGRect = .zero
    var pencilAltitude: CGFloat = .pi / 2
    var pencilAzimuth: CGFloat = 0
    var grainSeed: UInt64 = 0
    var grainZoom: CGFloat = 1
    var tool: DrawingTool = .fineliner
    var renderQuality = RenderQualitySettings.default
    var inkDiameter: CGFloat = 1.8
    var markerRectangular = false
    var fountainNib = false
    var brushNib = false
    var brushPressure = 2
    var brushForce: CGFloat = 0
    var fountainRounding = 0
    var fountainPressure = 2
    var fountainForce: CGFloat = 0
    var fountainSharpness = 50
    var fountainRoll: CGFloat = 0
    var nibRoll: CGFloat = 0
    var inkColor: UIColor = UIColor(red: 0.13, green: 0.17, blue: 0.15, alpha: 1)
    var eraserDiameter: CGFloat = 20
    var eraserNoteClip: CGRect?
    var eraserOcclusions: [CGRect] = []
    var eraserOverdrawTables: [InkStroke] = []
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
                    altitude: pencilAltitude, azimuth: pencilAzimuth, force: 0.34,
                    seed: grainSeed, particleScale: grainZoom,
                    densityScale: CGFloat(renderQuality.pencilGrainScale),
                    pressureEnabled: true, tiltEnabled: true)
                break
            }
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
                // Brush hover must show the same pressure-shaped stamp as the
                // first painted sample, not the unscaled base width.
                let diameter = brushNib ? max(0.7, inkDiameter *
                    BrushNib.widthFactor(pressure: brushForce,
                                         sensitivity: brushPressure)) : inkDiameter
                ctx.fillEllipse(in: CGRect(x: location.x - diameter / 2,
                                           y: location.y - diameter / 2,
                                           width: diameter, height: diameter))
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
            // V100 (#12): Redraw table lines on top of the eraser circle so eraser hover &
            // active erasing smoothly appear UNDERNEATH table lines!
            if !eraserOverdrawTables.isEmpty && fullPage.width > 0 {
                ctx.saveGState()
                ctx.clip(to: circle.insetBy(dx: -3, dy: -3))
                for stroke in eraserOverdrawTables {
                    guard let td = stroke.tableData else { continue }
                    TableGeometry.drawTable(td, appearance: stroke.appearance, in: ctx, frame: fullPage)
                }
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
    }
}

// A separate, pass-through overlay keeps the projected shadow above every toolbar.
// Renders the silhouette into a compact cached sprite layer and updates position
// and rotation on the GPU with zero full-screen backing store or per-frame redraw.
private final class PencilHoverOverlay: UIView {
    var location: CGPoint = .zero
    var azimuth: CGFloat = 0
    var altitude: CGFloat = .pi / 2
    var showShadow = false {
        didSet {
            if !showShadow {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                shadowSpriteLayer.isHidden = true
                CATransaction.commit()
            }
        }
    }

    private let shadowSpriteLayer = CALayer()
    private var renderedTilt: CGFloat = -1
    private var renderedScale: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        shadowSpriteLayer.actions = [
            "position": NSNull(),
            "transform": NSNull(),
            "bounds": NSNull(),
            "anchorPoint": NSNull(),
            "contents": NSNull(),
            "hidden": NSNull(),
            "contentsScale": NSNull(),
        ]
        shadowSpriteLayer.isHidden = true
        layer.addSublayer(shadowSpriteLayer)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        shadowSpriteLayer.contentsScale = scale
        if showShadow { updateShadowSprite() }
    }

    override func setNeedsDisplay() {
        updateShadowSprite()
    }

    private func updateShadowSprite() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard showShadow else {
            shadowSpriteLayer.isHidden = true
            return
        }
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let tilt = pow(max(0, min(1, 1 - altitude / (.pi / 2))), 1.5)
        if shadowSpriteLayer.contents == nil ||
            abs(tilt - renderedTilt) > 0.02 ||
            abs(scale - renderedScale) > 0.01 {
            rebuildShadowSprite(tilt: tilt, screenScale: scale)
        }
        shadowSpriteLayer.isHidden = false
        shadowSpriteLayer.position = location
        shadowSpriteLayer.setAffineTransform(CGAffineTransform(rotationAngle: azimuth))
    }

    private func rebuildShadowSprite(tilt: CGFloat, screenScale: CGFloat) {
        // 2.25× the previous silhouette. Upright => short visible shaft;
        // shallow shading => a long projected shaft and correspondingly long fade.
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

        let originPadX: CGFloat = 12
        let spriteWidth = ceil(length + originPadX + 6)
        let spriteHeight = ceil(halfWidth * 2 + 8)
        let centerY = spriteHeight / 2
        func p(_ forward: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: originPadX + forward, y: centerY + side)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = screenScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: spriteWidth, height: spriteHeight), format: format)
        let image = renderer.image { rendererContext in
            let ctx = rendererContext.cgContext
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
        renderedTilt = tilt
        renderedScale = screenScale
        shadowSpriteLayer.contentsScale = screenScale
        shadowSpriteLayer.bounds = CGRect(x: 0, y: 0, width: spriteWidth, height: spriteHeight)
        shadowSpriteLayer.anchorPoint = CGPoint(x: originPadX / spriteWidth, y: 0.5)
        shadowSpriteLayer.contents = image.cgImage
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

    override func setNeedsDisplay() {
        let hasContent = !marks.isEmpty || hover != nil || contact != nil
        if !hasContent {
            if !isHidden { isHidden = true }
            return
        }
        if isHidden { isHidden = false }
        super.setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !bounds.isEmpty else { return }
        ctx.saveGState()
        // Clip to the full screen (not just the paper) so an active laser
        // sweep stays visible across off-page margins while hiding behind
        // every toolbar and open window.
        ctx.clip(to: bounds)
        for exclusion in exclusionRects {
            let blocked = exclusion.intersection(bounds)
            guard !blocked.isNull, !blocked.isEmpty else { continue }
            let allowed = UIBezierPath(rect: bounds)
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

extension NotebookView: PHPickerViewControllerDelegate,
                        UIImagePickerControllerDelegate,
                        UINavigationControllerDelegate,
                        VNDocumentCameraViewControllerDelegate,
                        UIDocumentPickerDelegate,
                        UIAdaptivePresentationControllerDelegate {
    private func consumePendingImageAnchor() -> CGPoint {
        let anchor = pendingImageAnchorScreen ?? imageInsertionAnchorScreenPoint()
        pendingImageAnchorScreen = nil
        return anchor
    }

    private func restoreToolIfSystemImportCanceled() {
        if !systemImageImportDelivered {
            restoreToolAfterPreparedPanel()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        pendingImageAnchorScreen = nil
        activeImagePlaygroundDelegate = nil
        restoreToolIfSystemImportCanceled()
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let anchorScreen = consumePendingImageAnchor()
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else {
            // V87 (#10): Closing PHPicker without picking restores the previous tool.
            restoreToolIfSystemImportCanceled()
            return
        }
        // Reject animated GIFs (normal photos, Live Photos key frame, and screenshots accepted).
        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            showNotice("GIFs werden nicht unterstützt")
            restoreToolIfSystemImportCanceled()
            return
        }
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            restoreToolIfSystemImportCanceled()
            return
        }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let image = object as? UIImage {
                    self.insertCanvasImage(image, atScreenPoint: anchorScreen)
                } else {
                    self.restoreToolIfSystemImportCanceled()
                }
            }
        }
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let anchorScreen = consumePendingImageAnchor()
        let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
        picker.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            if let image {
                self.insertCanvasImage(image, atScreenPoint: anchorScreen)
            } else {
                self.restoreToolIfSystemImportCanceled()
            }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        pendingImageAnchorScreen = nil
        picker.dismiss(animated: true) { [weak self] in
            self?.restoreToolIfSystemImportCanceled()
        }
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFinishWith scan: VNDocumentCameraScan) {
        let anchorScreen = consumePendingImageAnchor()
        controller.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            guard scan.pageCount > 0 else {
                self.restoreToolIfSystemImportCanceled()
                return
            }
            for pageIdx in 0..<scan.pageCount {
                let offset = CGFloat(pageIdx) * 18
                let pt = CGPoint(x: anchorScreen.x + offset, y: anchorScreen.y + offset)
                self.insertCanvasImage(scan.imageOfPage(at: pageIdx), atScreenPoint: pt)
            }
        }
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        pendingImageAnchorScreen = nil
        controller.dismiss(animated: true) { [weak self] in
            self?.restoreToolIfSystemImportCanceled()
        }
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFailWithError error: Error) {
        pendingImageAnchorScreen = nil
        controller.dismiss(animated: true) { [weak self] in
            self?.restoreToolIfSystemImportCanceled()
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let anchorScreen = consumePendingImageAnchor()
        guard let url = urls.first else {
            restoreToolIfSystemImportCanceled()
            return
        }
        if url.pathExtension.lowercased() == "gif" {
            showNotice("GIFs werden nicht unterstützt")
            restoreToolIfSystemImportCanceled()
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
            insertCanvasImage(image, atScreenPoint: anchorScreen)
        } else {
            showNotice("Bild konnte nicht geladen werden")
            restoreToolIfSystemImportCanceled()
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingImageAnchorScreen = nil
        restoreToolIfSystemImportCanceled()
    }
}

// MARK: - V88 (#13): iPadOS Multitasking Drag & Drop Images from Other Apps

extension NotebookView: UIDropInteractionDelegate {
    private func setExternalDropScrollLocked(_ locked: Bool) {
        if locked {
            if !externalDropActive {
                externalDropActive = true
                externalDropLockedOffset = fingerScrollView.contentOffset
                fingerScrollView.setContentOffset(fingerScrollView.contentOffset, animated: false)
                fingerScrollView.isScrollEnabled = false
                fingerScrollView.panGestureRecognizer.isEnabled = false
                fingerScrollView.pinchGestureRecognizer?.isEnabled = false
            }
        } else if externalDropActive {
            externalDropActive = false
            externalDropLockedOffset = nil
            fingerScrollView.isScrollEnabled = true
            fingerScrollView.panGestureRecognizer.isEnabled = true
            fingerScrollView.pinchGestureRecognizer?.isEnabled = true
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         canHandle session: UIDropSession) -> Bool {
        session.canLoadObjects(ofClass: UIImage.self) ||
            session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidEnter session: UIDropSession) {
        // V89: Prevent iPadOS drag-edge auto-scrolling from frantically panning the canvas.
        setExternalDropScrollLocked(true)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        setExternalDropScrollLocked(true)
        if let locked = externalDropLockedOffset, fingerScrollView.contentOffset != locked {
            fingerScrollView.setContentOffset(locked, animated: false)
        }
        let loc = session.location(in: self)
        guard containsPage(loc) else {
            return UIDropProposal(operation: .cancel)
        }
        return UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidExit session: UIDropSession) {
        setExternalDropScrollLocked(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidEnd session: UIDropSession) {
        setExternalDropScrollLocked(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         performDrop session: UIDropSession) {
        setExternalDropScrollLocked(false)
        let dropPoint = session.location(in: self)
        guard containsPage(dropPoint) else { return }
        if session.canLoadObjects(ofClass: UIImage.self) {
            session.loadObjects(ofClass: UIImage.self) { [weak self] items in
                guard let self else { return }
                let images = items.compactMap { $0 as? UIImage }
                DispatchQueue.main.async {
                    for (idx, image) in images.enumerated() {
                        let offset = CGFloat(idx) * 20
                        let pt = CGPoint(x: dropPoint.x + offset, y: dropPoint.y + offset)
                        self.insertCanvasImage(image, atScreenPoint: pt)
                    }
                }
            }
            return
        }
        for (idx, item) in session.items.enumerated() {
            let provider = item.itemProvider
            guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { continue }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                guard let self, let data, let image = UIImage(data: data) else { return }
                DispatchQueue.main.async {
                    let offset = CGFloat(idx) * 20
                    let pt = CGPoint(x: dropPoint.x + offset, y: dropPoint.y + offset)
                    self.insertCanvasImage(image, atScreenPoint: pt)
                }
            }
        }
    }
}

// MARK: - V89: Text Tool Lifecycle, Two-Mode Lasso, Inline Style Runs & Keyboard Auto-Pan

extension NotebookView: UITextViewDelegate {
    private func configureTextEditorOverlay() {
        textEditorContainer.isHidden = true
        textEditorContainer.backgroundColor = .clear
        textEditorContainer.layer.cornerCurve = .continuous
        textEditorContainer.clipsToBounds = false

        textEditorView.backgroundColor = .clear
        textEditorView.isScrollEnabled = false
        textEditorView.delegate = self
        textEditorView.textContainer.lineFragmentPadding = 0
        textEditorView.textContainerInset = .zero
        textEditorView.autocorrectionType = .default
        textEditorView.spellCheckingType = .default
        textEditorView.tintColor = AppTheme.selected
        textEditorContainer.addSubview(textEditorView)

        // V89: Clean solid border only in "Text bearbeiten" (drawn by SelectionOverlay).
        // Keep legacy handles hidden so there are no extra floating pills in Text Edit mode.
        textEditorMovePill.isHidden = true
        textEditorWidthHandle.isHidden = true

        insertSubview(textEditorContainer, belowSubview: selectionOverlay)

        // V89: Keyboard observers for PAN-ONLY auto-scroll (never zooming).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil)
    }

    private func isPointInsideTextEditor(_ screenPoint: CGPoint) -> Bool {
        guard editingTextStrokeID != nil, !textEditorContainer.isHidden else { return false }
        let local = textEditorContainer.convert(screenPoint, from: self)
        return textEditorContainer.bounds.insetBy(dx: -8, dy: -8).contains(local)
    }

    private func refreshTextDock(vertical: Bool? = nil) {
        let isVert = vertical ?? (floatingDock == .left || floatingDock == .right)
        textDock.update(formatting: activeTextFormatting,
                        isPinned: isTextToolPinned,
                        activeControl: activeTextPopoverControl,
                        vertical: isVert)
        if editingTextStrokeID != nil {
            selectionBar.updateTextActionVisuals(formatting: activeTextFormatting,
                                                 activeAction: activeSelectionTextAction)
            selectionBar.setColors([activeTextFormatting.colorHex])
        }
    }

    private func hitTextStroke(at point: CGPoint, among candidates: [InkStroke]) -> UUID? {
        // Standalone Text Boxes sit on the very highest layer above Sticky Notes.
        for stroke in candidates.reversed() where stroke.isText && stroke.noteParent == nil {
            let corners = TextBoxGeometry.corners(of: stroke)
            if SelectionGeometry.contains(point, polygon: corners) {
                return stroke.id
            }
        }
        // V91 (#39): Text Boxes attached inside unfolded Sticky Notes.
        for stroke in candidates.reversed() where stroke.isText && stroke.noteParent != nil {
            if let pid = stroke.noteParent, indexedStroke(withID: pid)?.noteCollapsed == true {
                continue
            }
            let corners = TextBoxGeometry.corners(of: stroke)
            if SelectionGeometry.contains(point, polygon: corners) {
                return stroke.id
            }
        }
        return nil
    }

    /// V91 (#33): When the Selection Bar sits BELOW the active text box, grow/shrink
    /// the box UPWARD (anchorBottom = true) so the Selection Bar stays completely still;
    /// when the bar sits ABOVE, grow/shrink DOWNWARD (anchorBottom = false).
    private var shouldAnchorTextBoxBottom: Bool {
        guard !selectionBar.isHidden, selectionBar.alpha > 0.01,
              let box = SelectionGeometry.bounds(of: selectedStrokes) else { return false }
        let boxScreen = selectionOverlay.screen(box)
        return selectionBar.center.y > boxScreen.midY
    }

    /// V89: Mode 2 — "Textfeld bearbeiten": solid border + ONLY left/right width
    /// handles [6, 7] + top rotation handle + Selection Bar with the 6 text options.
    private func enterTextBoxEdit(for id: UUID) {
        guard let stroke = indexedStroke(withID: id), stroke.isText else { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        selectedIDs = [id]
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = true
        textSelectionMode = .textBoxEdit
        selectionPath = TextBoxGeometry.corners(of: stroke)
        updateSelectionOverlay()
    }

    /// Applies a box-wide formatting mutation to ALL currently selected text boxes
    /// (preserving each box's rotation angle and anchoring the edge nearest the
    /// Selection Bar so the bar does not jump while resizing font/family!).
    private func applySelectionTextMutation(_ mutate: (inout TextBoxData) -> Void) {
        let targets = selectedStrokes.filter(\.isText)
        guard !targets.isEmpty else { return }
        let anchorBottom = shouldAnchorTextBoxBottom
        let before = page.strokes
        let aspect = InkGeometry.pageAspect
        let refH = TextBoxGeometry.referenceWidth * aspect
        for i in page.strokes.indices where selectedIDs.contains(page.strokes[i].id) && page.strokes[i].isText {
            guard var data = page.strokes[i].textData else { continue }
            let oldInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            mutate(&data)
            let newInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            page.strokes[i].textData = data
            page.strokes[i].appearance.color = data.formatting.colorHex
            // V93: When Rahmenabstand / border thickness changes, expand or contract the
            // box around its text column so the border visibly moves outward/inward!
            if abs(newInset - oldInset) > 0.01 {
                let refBox = TextBoxGeometry.referenceBox(of: page.strokes[i])
                let newWidth = max(TextBoxGeometry.minimumWidthRef,
                                   min(TextBoxGeometry.referenceWidth * 0.94,
                                       refBox.widthRef + 2.0 * (newInset - oldInset)))
                let newHeight = TextBoxGeometry.measureHeightRef(data: data, widthRef: newWidth)
                let centerNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                         y: refBox.centerRef.y / refH)
                page.strokes[i] = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: centerNorm, widthRef: newWidth, heightRef: newHeight,
                    angle: refBox.angle, on: page.strokes[i])
            } else {
                page.strokes[i] = TextBoxGeometry.updatingHeight(of: page.strokes[i],
                                                                 anchorBottom: anchorBottom)
            }
        }
        if let firstFmt = selectedStrokes.first?.textData?.formatting {
            activeTextFormatting = firstFmt
            TextToolPreferences.shared.formatting = firstFmt
            selectionBar.updateTextActionVisuals(formatting: firstFmt,
                                                 activeAction: activeSelectionTextAction)
            refreshTextDock()
        }
        if selectedIDs.count == 1, let id = selectedIDs.first,
           let updated = indexedStroke(withID: id), updated.isText {
            selectionPath = TextBoxGeometry.corners(of: updated)
        }
        commitSelectionMutation(before)
        updateSelectionOverlay()
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
    }

    /// V91: Handles the 6 Text Selection Bar actions (FontSize, FontFamily, BoxStyle,
    /// Alignment, LineSpacing, Format) cleanly in BOTH `.textEdit` (live UITextView)
    /// AND `.textBoxEdit`!
    private func handleSelectionTextAction(_ action: SelectionAction) {
        let targets = selectedStrokes.filter(\.isText)
        guard !targets.isEmpty,
              let primaryData = targets.first?.textData,
              let button = selectionBar.buttons.first(where: { $0.0 == action })?.1 else { return }
        if activeSelectionTextAction == action && penPanel != nil {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        activeSelectionTextAction = action
        let isLiveEdit = editingTextStrokeID != nil
        let fmt = isLiveEdit ? activeTextFormatting : primaryData.formatting
        selectionBar.updateTextActionVisuals(formatting: fmt, activeAction: action)

        switch action {
        case .textFontSize:
            let vc = TextFontSizePopoverViewController(
                fontSize: fmt.fontSize,
                defaultSize: TextToolPreferences.shared.defaultFormatting.fontSize)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeSize = { [weak self] sz in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontSize = sz }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontSize = sz }
                }
            }
            vc.onResetSize = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.fontSize
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontSize = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontSize = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textFontFamily:
            let vc = TextFontFamilyPopoverViewController(
                selectedFamily: fmt.fontFamily,
                defaultFamily: TextToolPreferences.shared.defaultFormatting.fontFamily)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectFont = { [weak self] fam in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontFamily = fam }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontFamily = fam }
                }
            }
            vc.onResetFont = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.fontFamily
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontFamily = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontFamily = def }
                }
            }
            vc.onFontListChanged = { [weak self] in
                self?.refreshTextDock()
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textBoxStyle:
            let vc = TextBoxStylePopoverViewController(formatting: fmt, penStore: penSettings)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeBoxStyle = { [weak self] style in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.boxStyle = style }
                } else {
                    self.applySelectionTextMutation { $0.formatting.boxStyle = style }
                }
            }
            vc.onResetBoxStyle = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.boxStyle
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.boxStyle = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.boxStyle = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textAlignment:
            let vc = TextAlignmentPopoverViewController(alignment: fmt.alignment)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectAlignment = { [weak self] mode in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.alignment = mode }
                } else {
                    self.applySelectionTextMutation { $0.formatting.alignment = mode }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textLineSpacing:
            let vc = TextLineSpacingPopoverViewController(
                lineSpacing: fmt.lineSpacing,
                defaultLineSpacing: TextToolPreferences.shared.defaultFormatting.lineSpacing)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeLineSpacing = { [weak self] spacing in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.lineSpacing = spacing }
                } else {
                    self.applySelectionTextMutation { $0.formatting.lineSpacing = spacing }
                }
            }
            vc.onResetLineSpacing = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.lineSpacing
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.lineSpacing = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.lineSpacing = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textFormat:
            let states = isLiveEdit
                ? currentEditorFormatStates()
                : aggregatedSelectionFormatFlags(for: targets)
            let vc = TextFormattingPopoverViewController(
                bold: states.bold, italic: states.italic,
                underline: states.underline, strikethrough: states.strikethrough)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onToggleFlag = { [weak self] flag, enabled in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyFormatFlagToggle(flag, enabled: enabled)
                } else {
                    self.applySelectionTextMutation { data in
                        switch flag {
                        case .bold:
                            data.formatting.isBold = enabled
                            data.clearInlineOverrides(bold: true)
                        case .italic:
                            data.formatting.isItalic = enabled
                            data.clearInlineOverrides(italic: true)
                        case .underline:
                            data.formatting.isUnderline = enabled
                            data.clearInlineOverrides(underline: true)
                        case .strikethrough:
                            data.formatting.isStrikethrough = enabled
                            data.clearInlineOverrides(strikethrough: true)
                        }
                    }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        default:
            break
        }
    }

    private func aggregatedSelectionFormatFlags(for strokes: [InkStroke])
        -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        var bVals: Set<Bool> = [], iVals: Set<Bool> = []
        var uVals: Set<Bool> = [], sVals: Set<Bool> = []
        for s in strokes {
            guard let d = s.textData else { continue }
            let len = (d.text as NSString).length
            let flags = len > 0
                ? d.effectiveFlags(in: NSRange(location: 0, length: len))
                : (d.formatting.isBold, d.formatting.isItalic, d.formatting.isUnderline, d.formatting.isStrikethrough)
            if let v = flags.bold { bVals.insert(v) } else { bVals.insert(true); bVals.insert(false) }
            if let v = flags.italic { iVals.insert(v) } else { iVals.insert(true); iVals.insert(false) }
            if let v = flags.underline { uVals.insert(v) } else { uVals.insert(true); uVals.insert(false) }
            if let v = flags.strikethrough { sVals.insert(v) } else { sVals.insert(true); sVals.insert(false) }
        }
        return (
            bVals.count == 1 ? bVals.first : nil,
            iVals.count == 1 ? iVals.first : nil,
            uVals.count == 1 ? uVals.first : nil,
            sVals.count == 1 ? sVals.first : nil
        )
    }

    /// Applies a box-wide formatting change (FontFamily, FontSize, BoxStyle, Alignment, LineSpacing, Favorite)
    /// to active formatting + currently edited text box (or selected text boxes).
    private func applyBoxWideTextFormattingChange(_ mutate: (inout TextFormatting) -> Void,
                                                  clearAllInlineRuns: Bool = false) {
        mutate(&activeTextFormatting)
        mutate(&activeTypingFormatting)
        TextToolPreferences.shared.formatting = activeTextFormatting
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let oldInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            mutate(&data.formatting)
            let newInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            if clearAllInlineRuns {
                data.clearInlineOverrides(color: true, bold: true, italic: true,
                                          underline: true, strikethrough: true)
            }
            page.strokes[idx].textData = data
            page.strokes[idx].appearance.color = data.formatting.colorHex
            if !textEditorIsAutoGrowing && abs(newInset - oldInset) > 0.01 {
                let refBox = TextBoxGeometry.referenceBox(of: page.strokes[idx])
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let newWidth = max(TextBoxGeometry.minimumWidthRef,
                                   min(TextBoxGeometry.referenceWidth * 0.94,
                                       refBox.widthRef + 2.0 * (newInset - oldInset)))
                let newHeight = TextBoxGeometry.measureHeightRef(data: data, widthRef: newWidth)
                let centerNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                         y: refBox.centerRef.y / refH)
                page.strokes[idx] = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: centerNorm, widthRef: newWidth, heightRef: newHeight,
                    angle: refBox.angle, on: page.strokes[idx])
            }
            syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
            recomputeEditingTextBoxGeometry()
            layoutActiveTextEditor()
            selectionBar.updateTextActionVisuals(formatting: activeTextFormatting,
                                                 activeAction: activeSelectionTextAction)
        } else if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            applySelectionTextMutation { data in
                mutate(&data.formatting)
                if clearAllInlineRuns {
                    data.clearInlineOverrides(color: true, bold: true, italic: true,
                                              underline: true, strikethrough: true)
                }
            }
        }
        refreshTextDock()
    }

    /// V89: Range-aware Format flag toggle (Bold / Italic / Underline / Strikethrough).
    /// - Marked selection in active UITextView -> applies ONLY to selected range!
    /// - Caret only in active UITextView -> updates active typing attributes for new characters!
    /// - No active editor -> applies to default formatting & selected text boxes!
    private func applyFormatFlagToggle(_ flag: TextFormattingPopoverViewController.FormatFlag,
                                       enabled: Bool) {
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                switch flag {
                case .bold:          data.applyInlineOverride(to: sel, bold: enabled)
                case .italic:        data.applyInlineOverride(to: sel, italic: enabled)
                case .underline:     data.applyInlineOverride(to: sel, underline: enabled)
                case .strikethrough: data.applyInlineOverride(to: sel, strikethrough: enabled)
                }
                page.strokes[idx].textData = data
                syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
                recomputeEditingTextBoxGeometry()
                layoutActiveTextEditor()
            } else {
                // Caret only: apply to future typing at cursor (and box base if text is still empty).
                switch flag {
                case .bold:          activeTypingFormatting.isBold = enabled
                case .italic:        activeTypingFormatting.isItalic = enabled
                case .underline:     activeTypingFormatting.isUnderline = enabled
                case .strikethrough: activeTypingFormatting.isStrikethrough = enabled
                }
                if data.text.isEmpty {
                    data.formatting.isBold = activeTypingFormatting.isBold
                    data.formatting.isItalic = activeTypingFormatting.isItalic
                    data.formatting.isUnderline = activeTypingFormatting.isUnderline
                    data.formatting.isStrikethrough = activeTypingFormatting.isStrikethrough
                    page.strokes[idx].textData = data
                }
                let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
                textEditorView.typingAttributes = TextToolPreferences.attributes(
                    for: activeTypingFormatting, scale: scale)
            }
            activeTextFormatting.isBold = activeTypingFormatting.isBold
            activeTextFormatting.isItalic = activeTypingFormatting.isItalic
            activeTextFormatting.isUnderline = activeTypingFormatting.isUnderline
            activeTextFormatting.isStrikethrough = activeTypingFormatting.isStrikethrough
            TextToolPreferences.shared.formatting = activeTextFormatting
            refreshTextDock()
            return
        }

        // Not in inline editor: update default formatting + any selected text boxes.
        applyBoxWideTextFormattingChange { fmt in
            switch flag {
            case .bold:          fmt.isBold = enabled
            case .italic:        fmt.isItalic = enabled
            case .underline:     fmt.isUnderline = enabled
            case .strikethrough: fmt.isStrikethrough = enabled
            }
        }
        if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            applySelectionTextMutation { data in
                switch flag {
                case .bold:          data.clearInlineOverrides(bold: true)
                case .italic:        data.clearInlineOverrides(italic: true)
                case .underline:     data.clearInlineOverrides(underline: true)
                case .strikethrough: data.clearInlineOverrides(strikethrough: true)
                }
            }
        }
    }

    /// V89: Range-aware Color change in Bar 3:
    /// - Marked selection -> recolors ONLY selected range!
    /// - Caret only -> sets typing color for newly typed characters!
    /// - No active editor -> updates default color + selected text boxes!
    private func applyTextColorChange(_ hex: String) {
        activeTextFormatting.colorHex = hex
        activeTypingFormatting.colorHex = hex
        TextToolPreferences.shared.formatting = activeTextFormatting
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                data.applyInlineOverride(to: sel, colorHex: hex)
                page.strokes[idx].textData = data
                syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
            } else {
                if data.text.isEmpty {
                    data.formatting.colorHex = hex
                    page.strokes[idx].textData = data
                    page.strokes[idx].appearance.color = hex
                }
                let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
                textEditorView.typingAttributes = TextToolPreferences.attributes(
                    for: activeTypingFormatting, scale: scale)
            }
            refreshTextDock()
            selectionBar.setColors(selectedColorsForSelectionBar())
            return
        }
        if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            recolorSelection(hex)
        }
        refreshTextDock()
        selectionBar.setColors(selectedColorsForSelectionBar())
    }

    private func currentEditorFormatStates()
        -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           let data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                return data.effectiveFlags(in: sel)
            }
            return (activeTypingFormatting.isBold, activeTypingFormatting.isItalic,
                    activeTypingFormatting.isUnderline, activeTypingFormatting.isStrikethrough)
        }
        return (activeTextFormatting.isBold, activeTextFormatting.isItalic,
                activeTextFormatting.isUnderline, activeTextFormatting.isStrikethrough)
    }

    private func openFormsColorPicker(from source: AccessoryButton, fromPencil: Bool) {
        buttonFeedback(source, wasPencil: fromPencil)
        if penPanel != nil {
            let same = (penSource === source)
            closePenPanel(animated: same)
            if same { return }
        }
        if openPopover != nil { closePopover(animated: false) }
        let prefs = FormsToolPreferences.shared
        let pal = PenPaletteViewController(
            family: .main, store: penSettings,
            addingFromDock: false,
            initialColorHex: prefs.colorHex)
        pal.customTitle = "Farbe"
        pal.hideSettingsButton = true
        pal.formsFillEnabled = prefs.fillEnabled
        pal.formsFillOpacityStep = prefs.fillOpacityStep
        pal.onFormsFillChange = { [weak self] enabled, step in
            FormsToolPreferences.shared.fillEnabled = enabled
            FormsToolPreferences.shared.fillOpacityStep = step
            self?.formsDock.refreshShapeIcons()
        }
        pal.singleResetTitle = "Farbe zurücksetzen"
        pal.isSingleResetEnabled = {
            let p = FormsToolPreferences.shared
            return p.colorHex != FormsToolPreferences.defaultColorHex ||
                p.fillEnabled ||
                p.fillOpacityStep != 0
        }
        pal.onSingleReset = { [weak self, weak pal] in
            FormsToolPreferences.shared.colorHex = FormsToolPreferences.defaultColorHex
            FormsToolPreferences.shared.fillEnabled = false
            FormsToolPreferences.shared.fillOpacityStep = 0
            pal?.formsFillEnabled = false
            pal?.formsFillOpacityStep = 0
            self?.formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                                    colorHex: FormsToolPreferences.shared.colorHex,
                                    animated: false)
            self?.formsDock.refreshShapeIcons()
        }
        pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        pal.onSelectionColor = { [weak self] hex in
            FormsToolPreferences.shared.colorHex = hex
            self?.formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                                    colorHex: hex,
                                    animated: false)
        }
        showPenPanel(pal, from: source)
    }

    private func openFormsStrokeSettings(from source: AccessoryButton, fromPencil: Bool) {
        buttonFeedback(source, wasPencil: fromPencil)
        if penPanel != nil {
            let same = (penSource === source)
            closePenPanel(animated: same)
            if same { return }
        }
        if openPopover != nil { closePopover(animated: false) }
        let panel = FormsStrokeSettingsViewController()
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onChange = { [weak self] in self?.formsDock.refreshShapeIcons() }
        showPenPanel(panel, from: source)
    }

    // MARK: - V96 (#12): Forms Tool Shape Creation (Tap 1:1 / Drag Live -> Immediate Lasso Resize)

    private func buildFormsShapeStroke(subTool: FormsSubTool,
                                       startScreen: CGPoint,
                                       endScreen: CGPoint,
                                       isTap: Bool) -> InkStroke? {
        guard subTool.isShapeTool, pageFrame.width > 1, pageFrame.height > 1 else { return nil }
        let prefs = FormsToolPreferences.shared
        let rounding = prefs.effectiveCornerRounding
        let appearance = InkAppearance(
            color: prefs.colorHex,
            widthMM: prefs.widthMM,
            pattern: prefs.pattern,
            kind: "ballpoint",
            fillOpacity: prefs.effectiveFillOpacity)

        let rectNorm: CGRect
        if isTap {
            let centerNorm = normalized(startScreen)
            // Zoom-scaled 1:1 square matching Sticky Note's responsive screen size feel.
            let screenSide = min(176, max(104, min(canvasRect.width, canvasRect.height) * 0.22))
            let nw = min(0.92, screenSide / pageFrame.width)
            let nh = min(0.92, screenSide / pageFrame.height)
            let minX = max(0.015, min(0.985 - nw, centerNorm.x - nw * 0.5))
            let minY = max(0.015, min(0.985 - nh, centerNorm.y - nh * 0.5))
            rectNorm = CGRect(x: minX, y: minY, width: nw, height: nh)
        } else {
            let a = normalized(startScreen)
            let b = normalized(endScreen)
            let minX = max(0.005, min(0.995, min(a.x, b.x)))
            let maxX = max(0.005, min(0.995, max(a.x, b.x)))
            let minY = max(0.005, min(0.995, min(a.y, b.y)))
            let maxY = max(0.005, min(0.995, max(a.y, b.y)))
            let nw = max(12 / pageFrame.width, maxX - minX)
            let nh = max(12 / pageFrame.height, maxY - minY)
            rectNorm = CGRect(x: minX, y: minY, width: nw, height: nh)
        }

        let shape: InkShape
        switch subTool {
        case .square:
            let tl = CGPoint(x: rectNorm.minX, y: rectNorm.minY)
            let tr = CGPoint(x: rectNorm.maxX, y: rectNorm.minY)
            let br = CGPoint(x: rectNorm.maxX, y: rectNorm.maxY)
            let bl = CGPoint(x: rectNorm.minX, y: rectNorm.maxY)
            shape = InkShape(kind: .rectangle, start: tl, end: br,
                             corners: [tl, tr, br, bl], cornerRounding: rounding)
        case .circle:
            let center = CGPoint(x: rectNorm.midX, y: rectNorm.midY)
            if isTap {
                let rx = max(0.002, rectNorm.width * 0.5)
                shape = InkShape(kind: .circle, start: center,
                                 end: CGPoint(x: center.x + rx, y: center.y))
            } else {
                let rx = max(0.002, rectNorm.width * 0.5)
                let ry = max(0.002, rectNorm.height * 0.5)
                shape = InkShape(kind: .ellipse, start: center,
                                 end: CGPoint(x: center.x + rx, y: center.y + ry))
            }
        case .triangle:
            let apex = CGPoint(x: rectNorm.midX, y: rectNorm.minY)
            let br = CGPoint(x: rectNorm.maxX, y: rectNorm.maxY)
            let bl = CGPoint(x: rectNorm.minX, y: rectNorm.maxY)
            // V97 (#8): Pass `vertices:` (not `corners:`) so InkShape.polyline renders the triangle!
            shape = InkShape(kind: .polyline, start: apex, end: apex,
                             vertices: [apex, br, bl, apex], cornerRounding: rounding)
        case .diamond:
            // 45°-rotated rectangle whose vertices touch the 4 cardinal midpoints of rectNorm
            // (exact 45°-rotated 90° square on tap, and cleanly scalable diamond on drag).
            let top = CGPoint(x: rectNorm.midX, y: rectNorm.minY)
            let right = CGPoint(x: rectNorm.maxX, y: rectNorm.midY)
            let bottom = CGPoint(x: rectNorm.midX, y: rectNorm.maxY)
            let left = CGPoint(x: rectNorm.minX, y: rectNorm.midY)
            shape = InkShape(kind: .rectangle, start: top, end: bottom,
                             corners: [top, right, bottom, left], cornerRounding: rounding)
        case .mixed, .roundLines, .angularLines:
            return nil
        }

        // Attach to unfolded Sticky Note if created inside one.
        let centerNorm = CGPoint(x: rectNorm.midX, y: rectNorm.midY)
        let parentNoteID: UUID? = noteIndices.reversed().first(where: { index in
            page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                !page.strokes[index].noteCollapsed &&
                StickyNoteGeometry.contains(centerNorm, note: page.strokes[index])
        }).map { page.strokes[$0].id }

        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape,
                               appearance: appearance, noteParent: parentNoteID)
        stroke.setShape(shape)
        return stroke
    }

    private func commitFormsShapeAndEnterLassoResize(_ stroke: InkStroke) {
        let before = page.strokes
        page.strokes.append(stroke)
        commitSelectionMutation(before)
        select(.lasso)
        selectSingleStroke(stroke.id)
        performSelectionAction(.resize, feedback: false)
    }

    private func placeFormsShapeByTap(at location: CGPoint) {
        guard containsPage(location) else { return }
        let subTool = FormsToolPreferences.shared.selectedSubTool
        guard let stroke = buildFormsShapeStroke(
            subTool: subTool, startScreen: location, endScreen: location, isTap: true) else {
            return
        }
        commitFormsShapeAndEnterLassoResize(stroke)
    }

    private func beginFormsShapeTouch(_ touch: UITouch, at location: CGPoint) {
        guard activeFormsTouch == nil else { return }
        if penPanel != nil { closePenPanel(animated: true) }
        if openPopover != nil { closePopover(animated: true) }
        closeArrowheadBar(animated: true)
        activeFormsTouch = touch
        formsDragStartScreen = location
        formsDragCurrentScreen = location
        formsHasDragged = false
        formsPreviewStroke = nil
        formsFreehandSamples.removeAll(keepingCapacity: true)
        formsFreehandParentNote = nil
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            formsFreehandStartTime = touch.timestamp
            let startNorm = normalized(location)
            formsFreehandParentNote = noteIndices.reversed().first(where: { index in
                page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                    !page.strokes[index].noteCollapsed &&
                    StickyNoteGeometry.contains(startNorm, note: page.strokes[index])
            }).map { page.strokes[$0].id }
            let s = StrokeSample(x: Double(startNorm.x), y: Double(startNorm.y),
                                 time: 0, force: 0.5, altitude: 1, azimuth: 0, roll: 0)
            formsFreehandSamples.append(s)
        }
    }

    private func updateFormsShapeTouch(_ touch: UITouch, event: UIEvent? = nil) {
        guard touch === activeFormsTouch else { return }
        let pt = touch.location(in: self)
        formsDragCurrentScreen = pt
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            let updates = event?.coalescedTouches(for: touch) ?? [touch]
            for u in updates {
                let loc = u.preciseLocation(in: self)
                let norm = normalized(loc)
                if let last = formsFreehandSamples.last,
                   hypot((norm.x - CGFloat(last.x)) * pageFrame.width,
                         (norm.y - CGFloat(last.y)) * pageFrame.height) < 1.0 {
                    continue
                }
                let s = StrokeSample(x: Double(norm.x), y: Double(norm.y),
                                     time: max(0, u.timestamp - formsFreehandStartTime),
                                     force: 0.5, altitude: 1, azimuth: 0, roll: 0)
                formsFreehandSamples.append(s)
            }
            if !formsHasDragged && hypot(pt.x - formsDragStartScreen.x, pt.y - formsDragStartScreen.y) >= 6 {
                formsHasDragged = true
            }
            guard formsFreehandSamples.count >= 2 else { return }
            let prefs = FormsToolPreferences.shared
            let appearance = InkAppearance(
                color: prefs.colorHex,
                widthMM: prefs.widthMM,
                pattern: prefs.pattern,
                kind: "ballpoint",
                fillOpacity: 0)
            formsPreviewStroke = InkStroke(
                tool: .drawShape,
                samples: formsFreehandSamples,
                appearance: appearance,
                noteParent: formsFreehandParentNote)
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
            if pencilKitProjection.superview == nil { setNeedsDisplay() }
            return
        }
        if !formsHasDragged && hypot(pt.x - formsDragStartScreen.x, pt.y - formsDragStartScreen.y) >= 10 {
            formsHasDragged = true
        }
        guard formsHasDragged else { return }
        formsPreviewStroke = buildFormsShapeStroke(
            subTool: subTool,
            startScreen: formsDragStartScreen,
            endScreen: formsDragCurrentScreen,
            isTap: false)
        syncActiveLiveOverlayLayers()
        updateLiveOverlayTipRectForCurrentState()
        pencilKitProjection.invalidateLiveInk()
        if pencilKitProjection.superview == nil { setNeedsDisplay() }
    }

    private func endFormsShapeTouch(_ touch: UITouch, cancelled: Bool) {
        guard touch === activeFormsTouch else { return }
        let endPt = touch.location(in: self)
        let wasDrag = formsHasDragged
        let startPt = formsDragStartScreen
        let freehandSamples = formsFreehandSamples
        let freehandParent = formsFreehandParentNote
        activeFormsTouch = nil
        formsHasDragged = false
        formsPreviewStroke = nil
        formsFreehandSamples.removeAll(keepingCapacity: true)
        formsFreehandParentNote = nil
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateLiveInk()
        if pencilKitProjection.superview == nil { setNeedsDisplay() }
        guard !cancelled else { return }
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            guard freehandSamples.count >= 2 else { return }
            let prefs = FormsToolPreferences.shared
            var finalAppearance = InkAppearance(
                color: prefs.colorHex,
                widthMM: prefs.widthMM,
                pattern: prefs.pattern,
                kind: "ballpoint",
                fillOpacity: 0)
            let resultShape: InkShape?
            switch subTool {
            case .roundLines:
                resultShape = DynamicCurveGeometry.fitDynamicCurve(
                    samples: freehandSamples,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
            case .angularLines:
                resultShape = DynamicCurveGeometry.fitDynamicElbow(
                    samples: freehandSamples,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
            case .mixed:
                let recognized = DynamicCurveGeometry.classifyMixedFormsStroke(
                    samples: freehandSamples,
                    pageWidth: pageFrame.width,
                    rounding: prefs.effectiveCornerRounding,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
                if let s = recognized,
                   (s.kind == .circle || s.kind == .ellipse || s.kind == .rectangle || s.isClosed) {
                    finalAppearance.fillOpacity = prefs.effectiveFillOpacity
                }
                resultShape = recognized
            default:
                resultShape = nil
            }
            guard let finalShape = resultShape else { return }
            var stroke = InkStroke(tool: .drawShape, samples: [], shape: finalShape,
                                   appearance: finalAppearance, noteParent: freehandParent)
            stroke.setShape(finalShape)
            let before = page.strokes
            page.strokes.append(stroke)
            commitSelectionMutation(before)
            return
        }
        guard let stroke = buildFormsShapeStroke(
            subTool: subTool,
            startScreen: startPt,
            endScreen: endPt,
            isTap: !wasDrag) else { return }
        commitFormsShapeAndEnterLassoResize(stroke)
    }

    // MARK: - V97 (#15): Floating Arrowhead Selector Bar & Delete Point Prompt

    private func openArrowheadBar(for action: SelectionAction, from anchor: UIView) {
        closeArrowheadBar(animated: false)
        let isStart = (action == .lineStartArrow)
        let currentStyle: FormsArrowheadStyle = selectedStrokes.first?.shape.map {
            isStart ? $0.startArrowhead : $0.endArrowhead
        } ?? .none
        let bar = ArrowheadBarPopoverView(frame: .zero)
        bar.configure(isEnd: !isStart, currentStyle: currentStyle)
        bar.onSelect = { [weak self] style in
            self?.applyArrowheadChange(style: style, isStart: isStart)
        }
        arrowheadBarPopover = bar
        arrowheadBarAction = action
        arrowheadBarAnchor = anchor
        // V99 (#4): Highlight the exact line/curve endpoint currently being edited with a red circle.
        if let shape = selectedStrokes.first?.shape {
            let endpoint = isStart ? (shape.vertices.first ?? shape.start) : (shape.vertices.last ?? shape.end)
            selectionOverlay.highlightedArrowEndpoint = endpoint
            selectionOverlay.setNeedsDisplay()
        }
        positionArrowheadBar()
        bar.alpha = 0
        bar.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        addSubview(bar)
        bringSubviewToFront(hoverOverlay)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            bar.alpha = 1
            bar.transform = .identity
        }
    }

    /// V98 (#11): Positions the arrowhead picker bar either above OR below `selectionBar`
    /// depending on which side has more free screen space.
    private func positionArrowheadBar() {
        guard let bar = arrowheadBarPopover else { return }
        let anchorView = arrowheadBarAnchor ?? selectionBar
        let anchorRect = anchorView.convert(anchorView.bounds, to: self)
        let size = ArrowheadBarPopoverView.barSize
        let safeLeft = workspaceLeft + 10
        let safeRight = bounds.maxX - 10 - size.width
        let x = max(safeLeft, min(safeRight, anchorRect.midX - size.width * 0.5))
        let gap: CGFloat = 8
        let safeTop = canvasRect.minY + 8
        let safeBottom = bounds.height - max(safeAreaInsets.bottom, activeKeyboardHeight) - 8
        let spaceAbove = selectionBar.frame.minY - safeTop
        let spaceBelow = safeBottom - selectionBar.frame.maxY
        let aboveY = selectionBar.frame.minY - gap - size.height
        let belowY = selectionBar.frame.maxY + gap
        let placeBelow = (spaceBelow > spaceAbove && belowY + size.height <= safeBottom) ||
            (aboveY < safeTop && belowY + size.height <= safeBottom)
        let rawY = placeBelow ? belowY : aboveY
        let y = max(safeTop, min(safeBottom - size.height, rawY))
        bar.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func closeArrowheadBar(animated: Bool) {
        if selectionOverlay.highlightedArrowEndpoint != nil {
            selectionOverlay.highlightedArrowEndpoint = nil
            selectionOverlay.setNeedsDisplay()
        }
        guard let bar = arrowheadBarPopover else { return }
        arrowheadBarPopover = nil
        arrowheadBarAction = nil
        arrowheadBarAnchor = nil
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 0
                bar.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            } completion: { _ in
                bar.removeFromSuperview()
            }
        } else {
            bar.removeFromSuperview()
        }
    }

    private func applyArrowheadChange(style: FormsArrowheadStyle, isStart: Bool) {
        let before = page.strokes
        var changed = false
        for idx in page.strokes.indices where selectedIDs.contains(page.strokes[idx].id) {
            guard page.strokes[idx].supportsArrowheads,
                  var shape = page.strokes[idx].shape else { continue }
            if isStart {
                if shape.startArrowhead != style {
                    shape.startArrowhead = style
                    page.strokes[idx].setShape(shape)
                    changed = true
                }
            } else {
                if shape.endArrowhead != style {
                    shape.endArrowhead = style
                    page.strokes[idx].setShape(shape)
                    changed = true
                }
            }
        }
        arrowheadBarPopover?.configure(isEnd: !isStart, currentStyle: style)
        guard changed else { return }
        commitSelectionMutation(before)
        pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                         force: true, allowsHighResolutionRefresh: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        invalidateInk(bounds)
    }

    // MARK: - V100 (#12): Complete Table Tool Overhaul (Direct 1×1 Draw, Resize Box, Green Divider Dots & Drag-to-Delete, Collision & Leapfrog Move)

    private enum TableResizeControlHit {
        case addColumn
        case addRow
        case dividerDot(Int)
        case boxHandle(Int)
    }

    private var selectedTableStroke: InkStroke? {
        guard selectedIDs.count == 1, let id = selectedIDs.first,
              let stroke = indexedStroke(withID: id), stroke.isTable else { return nil }
        return stroke
    }

    private func beginTableDrawTouch(_ touch: UITouch, at location: CGPoint) {
        guard activeTableDrawTouch == nil else { return }
        closePenPanel(animated: true)
        closePopover(animated: true)
        clearSelection()
        activeTableDrawTouch = touch
        activePencil = touch
        tableDrawStartScreen = location
        tableDrawCurrentScreen = location
        tableDrawHasDragged = false
        formsPreviewStroke = nil
        updateHistoryButtons()
        updateHoverCursor()
    }

    private func updateTableDrawTouch(_ touch: UITouch) {
        let loc = touch.location(in: self)
        tableDrawCurrentScreen = loc
        let dist = hypot(loc.x - tableDrawStartScreen.x, loc.y - tableDrawStartScreen.y)
        if !tableDrawHasDragged && dist >= 5 {
            tableDrawHasDragged = true
        }
        guard tableDrawHasDragged else { return }
        let startNorm = normalized(tableDrawStartScreen)
        let curNorm = normalized(loc)
        let rect = CGRect(x: min(startNorm.x, curNorm.x),
                          y: min(startNorm.y, curNorm.y),
                          width: abs(curNorm.x - startNorm.x),
                          height: abs(curNorm.y - startNorm.y))
        let table = TableGeometry.makeSingleCellTable(from: rect)
        let widthMM = TableGeometry.autoWidthMM(forNormalizedRect: table.bounds, pageWidth: pageFrame.width)
        formsPreviewStroke = TableGeometry.makeStroke(table: table, widthMM: widthMM)
        syncActiveLiveOverlayLayers()
        updateLiveOverlayTipRectForCurrentState()
        pencilKitProjection.invalidateLiveInk()
        invalidateInk(bounds)
    }

    private func endTableDrawTouch(_ touch: UITouch, cancelled: Bool) {
        let startScreen = tableDrawStartScreen
        let endScreen = touch.location(in: self)
        let hadDrag = tableDrawHasDragged
        activeTableDrawTouch = nil
        activePencil = nil
        tableDrawHasDragged = false
        formsPreviewStroke = nil
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateLiveInk()

        guard !cancelled else {
            invalidateInk(bounds)
            updateHistoryButtons()
            updateHoverCursor()
            return
        }

        let startNorm = normalized(startScreen)
        let originNorm: CGPoint
        let endNorm: CGPoint
        if hadDrag {
            originNorm = startNorm
            endNorm = normalized(endScreen)
        } else {
            // Quick tap without dragging: place a clean default 1×1 table centered on the tap.
            let halfW: CGFloat = 0.14
            let halfH: CGFloat = 0.085
            originNorm = CGPoint(x: startNorm.x - halfW, y: startNorm.y - halfH)
            endNorm = CGPoint(x: startNorm.x + halfW, y: startNorm.y + halfH)
        }
        let rect = CGRect(x: min(originNorm.x, endNorm.x),
                          y: min(originNorm.y, endNorm.y),
                          width: abs(endNorm.x - originNorm.x),
                          height: abs(endNorm.y - originNorm.y))
        let table = TableGeometry.makeSingleCellTable(from: rect)
        let widthMM = TableGeometry.autoWidthMM(forNormalizedRect: table.bounds, pageWidth: pageFrame.width)
        let stroke = TableGeometry.makeStroke(table: table, widthMM: widthMM)

        let before = page.strokes
        page.strokes.append(stroke)
        rebuildStrokeIndex()
        select(.lasso)
        selectTable(stroke.id)
        commitSelectionMutation(before)
        pencilKitProjection.invalidateDecorations()
        updateHistoryButtons()
        updateHoverCursor()
    }

    private func selectTable(_ id: UUID) {
        guard let stroke = indexedStroke(withID: id), stroke.isTable, let td = stroke.tableData else { return }
        if tool != .lasso || preparedTool != nil {
            select(.lasso)
        }
        selectedIDs = [id]
        selectionDirectShape = nil
        textSelectionMode = .none
        clippedHandleIndices = []
        selectionResize = true
        let b = td.bounds
        selectionPath = [
            CGPoint(x: b.minX, y: b.minY),
            CGPoint(x: b.maxX, y: b.minY),
            CGPoint(x: b.maxX, y: b.maxY),
            CGPoint(x: b.minX, y: b.maxY)
        ]
        updateSelectionOverlay()
        selectionOverlay.setNeedsDisplay()
    }

    private func activePageTables() -> [InkStroke] {
        guard !tableIndices.isEmpty else { return [] }
        var result: [InkStroke] = []
        result.reserveCapacity(tableIndices.count)
        for idx in tableIndices where page.strokes.indices.contains(idx) && page.strokes[idx].isTable {
            result.append(page.strokes[idx])
        }
        return result
    }

    private func hitTableLine(at screenPoint: CGPoint) -> UUID? {
        for idx in tableIndices.reversed() where page.strokes.indices.contains(idx) {
            let stroke = page.strokes[idx]
            guard stroke.isTable, let td = stroke.tableData else { continue }
            if TableGeometry.hitTestLine(screenPoint: screenPoint,
                                         table: td,
                                         pageFrame: pageFrame,
                                         tolerancePt: 13.0) {
                return stroke.id
            }
        }
        return nil
    }

    private func hitTableResizeControl(at screenPoint: CGPoint,
                                       for table: TableData,
                                       reach: CGFloat = 19.0) -> TableResizeControlHit? {
        let geom = TableGeometry.resizeBoxGeometry(for: table, pageFrame: pageFrame)
        let addReach = max(20.0, reach)
        if table.columnCount < TableGeometry.maxGridCount,
           hypot(screenPoint.x - geom.addColumnCenter.x,
                 screenPoint.y - geom.addColumnCenter.y) <= addReach {
            return .addColumn
        }
        if table.rowCount < TableGeometry.maxGridCount,
           hypot(screenPoint.x - geom.addRowCenter.x,
                 screenPoint.y - geom.addRowCenter.y) <= addReach {
            return .addRow
        }
        let dots = TableGeometry.dividerDots(for: table)
        var bestDot: Int?
        var bestDotDist = reach
        for (idx, dot) in dots.enumerated() {
            let pt = selectionOverlay.screen(dot.normPoint)
            let d = hypot(pt.x - screenPoint.x, pt.y - screenPoint.y)
            if d < bestDotDist {
                bestDotDist = d
                bestDot = idx
            }
        }
        if let bestDot { return .dividerDot(bestDot) }

        let box = geom.boxRect
        let boxHandles: [CGPoint] = [
            CGPoint(x: box.minX, y: box.minY), // 0: TL
            CGPoint(x: box.maxX, y: box.minY), // 1: TR
            CGPoint(x: box.maxX, y: box.maxY), // 2: BR
            CGPoint(x: box.minX, y: box.maxY), // 3: BL
            CGPoint(x: box.midX, y: box.minY), // 4: Top
            CGPoint(x: box.midX, y: box.maxY), // 5: Bottom
            CGPoint(x: box.minX, y: box.midY), // 6: Left
            CGPoint(x: box.maxX, y: box.midY)  // 7: Right
        ]
        var visibleBoxIndices = [0, 1, 2, 3]
        if box.width > 86 { visibleBoxIndices += [4, 5] }
        if box.height > 86 { visibleBoxIndices += [6, 7] }
        var bestHandle: Int?
        var bestHandleDist = reach + 2
        for idx in visibleBoxIndices {
            let pt = boxHandles[idx]
            let d = hypot(pt.x - screenPoint.x, pt.y - screenPoint.y)
            if d < bestHandleDist {
                bestHandleDist = d
                bestHandle = idx
            }
        }
        if let bestHandle { return .boxHandle(bestHandle) }
        return nil
    }

    private func beginTableInteraction(_ touch: UITouch, at screenPoint: CGPoint) -> Bool {
        guard activeTableTouch == nil,
              let tableStroke = selectedTableStroke,
              let td = tableStroke.tableData else { return false }

        let reach: CGFloat = touch.type == .pencil ? 18 : 22
        let isPencil = touch.type == .pencil

        // 1. Table Resize Mode controls: green `+` buttons, green divider dots, 4 corner + 4 edge handles.
        if selectionResize, let hit = hitTableResizeControl(at: screenPoint, for: td, reach: reach) {
            switch hit {
            case .addColumn:
                if let updated = TableGeometry.appendColumn(tableID: tableStroke.id, in: page.strokes) {
                    let before = page.strokes
                    page.strokes = updated
                    rebuildStrokeIndex()
                    refreshSelectedTablePath(tableID: tableStroke.id)
                    commitSelectionMutation(before)
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true, allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    pencilKitProjection.invalidateDecorations()
                    updateSelectionOverlay()
                    selectionOverlay.setNeedsDisplay()
                    interactionFeedback(selectionOverlay, pencil: isPencil)
                } else {
                    showTableBannerMessage("Kein Platz für eine weitere Spalte!")
                }
                if touch === activePencil {
                    activePencil = nil
                    updateHistoryButtons()
                }
                return true

            case .addRow:
                if let updated = TableGeometry.appendRow(tableID: tableStroke.id, in: page.strokes) {
                    let before = page.strokes
                    page.strokes = updated
                    rebuildStrokeIndex()
                    refreshSelectedTablePath(tableID: tableStroke.id)
                    commitSelectionMutation(before)
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true, allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    pencilKitProjection.invalidateDecorations()
                    updateSelectionOverlay()
                    selectionOverlay.setNeedsDisplay()
                    interactionFeedback(selectionOverlay, pencil: isPencil)
                } else {
                    showTableBannerMessage("Kein Platz für eine weitere Zeile!")
                }
                if touch === activePencil {
                    activePencil = nil
                    updateHistoryButtons()
                }
                return true

            case .dividerDot(let dotIdx):
                let dots = TableGeometry.dividerDots(for: td)
                guard dots.indices.contains(dotIdx) else { return false }
                let dot = dots[dotIdx]
                activeTableTouch = touch
                tableTouchDownScreen = screenPoint
                tableTouchMoved = false
                tablePendingDeleteAxis = nil
                tablePendingDeleteIndex = nil
                tableDragSession = TableGeometry.beginDragSession(
                    tableID: tableStroke.id,
                    target: .dividerDot(dot),
                    startNormPoint: normalized(screenPoint),
                    strokes: page.strokes)
                selectionOverlay.activeTableDotIndex = dotIdx
                selectionOverlay.activeTableBoxHandleIndex = nil
                selectionOverlay.manipulating = true
                setSelectionBarVisible(false)
                selectionOverlay.setNeedsDisplay()
                return true

            case .boxHandle(let handleIdx):
                activeTableTouch = touch
                tableTouchDownScreen = screenPoint
                tableTouchMoved = false
                tablePendingDeleteAxis = nil
                tablePendingDeleteIndex = nil
                let target: TableResizeDragTarget = handleIdx < 4
                    ? .corner(handleIdx)
                    : .edge(handleIdx)
                tableDragSession = TableGeometry.beginDragSession(
                    tableID: tableStroke.id,
                    target: target,
                    startNormPoint: normalized(screenPoint),
                    strokes: page.strokes)
                selectionOverlay.activeTableBoxHandleIndex = handleIdx
                selectionOverlay.activeTableDotIndex = nil
                selectionOverlay.manipulating = true
                setSelectionBarVisible(false)
                selectionOverlay.setNeedsDisplay()
                return true
            }
        }

        // 2. Free table line drag (Resize Mode) OR table body/line drag (Normal Lasso Mode) -> Move + Leapfrog!
        let hitsMoveTarget: Bool
        if selectionResize {
            hitsMoveTarget = TableGeometry.hitTestLine(screenPoint: screenPoint,
                                                       table: td,
                                                       pageFrame: pageFrame,
                                                       tolerancePt: isPencil ? 14 : 16)
        } else {
            hitsMoveTarget = td.bounds.contains(normalized(screenPoint)) ||
                TableGeometry.hitTestLine(screenPoint: screenPoint,
                                          table: td,
                                          pageFrame: pageFrame,
                                          tolerancePt: isPencil ? 14 : 16)
        }
        if hitsMoveTarget {
            activeTableTouch = touch
            tableTouchDownScreen = screenPoint
            tableTouchMoved = false
            tablePendingDeleteAxis = nil
            tablePendingDeleteIndex = nil
            tableDragSession = TableGeometry.beginDragSession(
                tableID: tableStroke.id,
                target: .moveLine,
                startNormPoint: normalized(screenPoint),
                strokes: page.strokes)
            selectionOverlay.activeTableBoxHandleIndex = nil
            selectionOverlay.activeTableDotIndex = nil
            selectionOverlay.manipulating = true
            // V100 (#12): Always hide Lasso Bar while moving a table!
            setSelectionBarVisible(false)
            selectionOverlay.setNeedsDisplay()
            return true
        }
        return false
    }

    private func updateTableInteraction(_ touch: UITouch) {
        guard var session = tableDragSession else { return }
        let loc = touch.location(in: self)
        if !tableTouchMoved && hypot(loc.x - tableTouchDownScreen.x, loc.y - tableTouchDownScreen.y) >= 4 {
            tableTouchMoved = true
        }
        guard tableTouchMoved else { return }

        let outcome = TableGeometry.evaluateDrag(session: &session, currentNormPoint: normalized(loc))
        tableDragSession = session
        tablePendingDeleteAxis = outcome.deleteAxis
        tablePendingDeleteIndex = outcome.deleteCellIndex
        page.strokes = outcome.updatedStrokes
        rebuildStrokeIndex()
        pencilKitModelRevision &+= 1
        pencilKitProjection.setCommitted(page.strokes,
                                         revision: pencilKitModelRevision,
                                         force: true,
                                         allowsHighResolutionRefresh: false)
        pencilKitProjectionRevision = pencilKitModelRevision
        pencilKitProjection.invalidateDecorations()

        refreshSelectedTablePath(tableID: session.tableID)
        selectionOverlay.tableDeleteHighlightRect = outcome.deleteHighlightRect
        selectionOverlay.tableDeleteBadgeScreenPoint = (outcome.deleteHighlightRect != nil) ? loc : nil
        // Keep Lasso Bar hidden for the entire duration of the table drag!
        updateSelectionOverlay()
        setSelectionBarVisible(false)
        selectionOverlay.setNeedsDisplay()
    }

    private func endTableInteraction(_ touch: UITouch, cancelled: Bool) {
        let wasMoved = tableTouchMoved
        let session = tableDragSession
        let deleteAxis = tablePendingDeleteAxis
        let deleteIdx = tablePendingDeleteIndex

        activeTableTouch = nil
        tableDragSession = nil
        tablePendingDeleteAxis = nil
        tablePendingDeleteIndex = nil
        selectionOverlay.activeTableBoxHandleIndex = nil
        selectionOverlay.activeTableDotIndex = nil
        selectionOverlay.tableDeleteHighlightRect = nil
        selectionOverlay.tableDeleteBadgeScreenPoint = nil
        selectionOverlay.manipulating = false

        if let session {
            if cancelled {
                page.strokes = session.initialStrokes
                rebuildStrokeIndex()
                refreshSelectedTablePath(tableID: session.tableID)
                pencilKitModelRevision &+= 1
                pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                 force: true, allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
                pencilKitProjection.invalidateDecorations()
            } else if let axis = deleteAxis, let targetIdx = deleteIdx {
                // Commit drag-to-delete column/row (and its cell contents)!
                let deleted: [InkStroke]?
                switch axis {
                case .vertical:
                    deleted = TableGeometry.deleteColumn(at: targetIdx, session: session)
                case .horizontal:
                    deleted = TableGeometry.deleteRow(at: targetIdx, session: session)
                }
                if let deleted {
                    page.strokes = deleted
                    rebuildStrokeIndex()
                    refreshSelectedTablePath(tableID: session.tableID)
                    commitSelectionMutation(session.initialStrokes)
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true, allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    pencilKitProjection.invalidateDecorations()
                }
            } else if wasMoved {
                commitSelectionMutation(session.initialStrokes)
                pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                 force: true, allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
                pencilKitProjection.invalidateDecorations()
            }
        }
        updateSelectionOverlay()
        selectionOverlay.setNeedsDisplay()
    }

    private func refreshSelectedTablePath(tableID: UUID) {
        guard let td = indexedStroke(withID: tableID)?.tableData else { return }
        let b = td.bounds
        selectionPath = [
            CGPoint(x: b.minX, y: b.minY),
            CGPoint(x: b.maxX, y: b.minY),
            CGPoint(x: b.maxX, y: b.maxY),
            CGPoint(x: b.minX, y: b.maxY)
        ]
    }

    private func layoutTableOverflowBanner() {
        let maxW = min(560, bounds.width - 32)
        let padX: CGFloat = 18
        let font = tableOverflowBanner.font ?? AppTheme.futuraDemi(14)
        let textRect = ((tableOverflowBanner.text ?? "") as NSString).boundingRect(
            with: CGSize(width: max(80, maxW - padX * 2), height: 80),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        let bannerW = min(maxW, ceil(textRect.width) + padX * 2)
        let bannerH = max(44, ceil(textRect.height) + 18)
        let bottomY = bounds.height - max(safeAreaInsets.bottom, 16) - bannerH - 12
        tableOverflowBanner.frame = CGRect(
            x: workspaceMidX - bannerW * 0.5,
            y: bottomY,
            width: bannerW,
            height: bannerH)
    }

    private func showTableBannerMessage(_ message: String) {
        tableOverflowBanner.text = message
        layoutTableOverflowBanner()
        bringSubviewToFront(tableOverflowBanner)
        bringSubviewToFront(hoverOverlay)
        tableOverflowBanner.isHidden = false
        tableOverflowBanner.transform = CGAffineTransform(translationX: 0, y: 16)
        UIView.animate(withDuration: 0.22, delay: 0,
                       usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.tableOverflowBanner.alpha = 1
            self.tableOverflowBanner.transform = .identity
        }
        tableOverflowTimer?.invalidate()
        tableOverflowTimer = Timer.scheduledTimer(withTimeInterval: 3.6, repeats: false) { [weak self] _ in
            guard let self else { return }
            UIView.animate(withDuration: 0.22, animations: {
                self.tableOverflowBanner.alpha = 0
                self.tableOverflowBanner.transform = CGAffineTransform(translationX: 0, y: 12)
            }, completion: { _ in
                if self.tableOverflowBanner.alpha < 0.05 {
                    self.tableOverflowBanner.isHidden = true
                    self.tableOverflowBanner.transform = .identity
                }
            })
        }
    }

    // MARK: - V100 (#13): Zeitmesser (Timer & Stopwatch) Floating Bar & Settings Popover

    private func toggleTimerBar(animated: Bool) {
        setTimerBarVisible(!isTimerBarVisible, animated: animated)
    }

    private func setTimerBarVisible(_ visible: Bool, animated: Bool) {
        guard isTimerBarVisible != visible else { return }
        isTimerBarVisible = visible
        squeezeRing.isTimerActive = visible
        if !visible && (penPanel is TimerSettingsPopoverViewController) {
            closePenPanel(animated: true)
        }
        let targetFrame = canonicalTimerBarFrame()
        let hiddenFrame = CGRect(x: bounds.width + 16, y: targetFrame.minY,
                                 width: targetFrame.width, height: targetFrame.height)
        if visible {
            timerBar.isHidden = false
            bringSubviewToFront(timerBar)
            bringSubviewToFront(penBubble)
            bringSubviewToFront(hoverOverlay)
            if animated {
                animatingTimerBar = true
                timerBar.frame = hiddenFrame
                timerBar.alpha = 0.2
                UIView.animate(withDuration: 0.30, delay: 0,
                               usingSpringWithDamping: 0.84, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.timerBar.frame = targetFrame
                    self.timerBar.alpha = 1
                    self.timerSelectedTile.alpha = 1
                } completion: { _ in
                    self.animatingTimerBar = false
                }
            } else {
                timerBar.frame = targetFrame
                timerBar.alpha = 1
                timerSelectedTile.alpha = 1
            }
        } else {
            if animated {
                animatingTimerBar = true
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
                    self.timerBar.frame = hiddenFrame
                    self.timerBar.alpha = 0
                    self.timerSelectedTile.alpha = 0
                } completion: { _ in
                    self.animatingTimerBar = false
                    if !self.isTimerBarVisible {
                        self.timerBar.isHidden = true
                    }
                }
            } else {
                timerBar.isHidden = true
                timerBar.alpha = 0
                timerSelectedTile.alpha = 0
            }
        }
        updateHoverCursor()
    }

    private func canonicalTimerBarFrame() -> CGRect {
        let canonicalHistory = canonicalHistoryFrames().rail
        let rightEdge = bounds.width - 14
        let maxW = max(180, bounds.width - 28)
        let width = min(maxW, timerBar.preferredWidth())
        return CGRect(x: max(14, rightEdge - width),
                      y: canonicalHistory.minY,
                      width: width,
                      height: canonicalHistory.height)
    }

    private func layoutTimerBar(animated: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let target = canonicalTimerBarFrame()
        if !isTimerBarVisible {
            timerBar.frame = CGRect(x: bounds.width + 16, y: target.minY,
                                    width: target.width, height: target.height)
            return
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.15,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.timerBar.frame = target
                self.timerBar.layoutIfNeeded()
                if self.penPanel is TimerSettingsPopoverViewController {
                    self.layoutPenPanel(animated: false)
                }
            }
        } else {
            timerBar.frame = target
            if penPanel is TimerSettingsPopoverViewController {
                layoutPenPanel(animated: false)
            }
        }
    }

    private func updateTimerTilePress() {
        guard let timerBtn = bar2UtilityButtons.first(where: { $0.0 == .timer })?.1 else { return }
        let pressed = timerBtn.isHighlighted && isTimerBarVisible
        UIView.animate(withDuration: pressed ? 0.08 : 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.timerSelectedTile.transform = pressed ? CGAffineTransform(scaleX: 0.90, y: 0.90) : .identity
        }
    }

    private func showTimerSettingsPopover(from source: UIView) {
        if penPanel is TimerSettingsPopoverViewController {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closePreparedPanel(restoreTool: false)
        let vc = TimerSettingsPopoverViewController()
        vc.onFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        showPenPanel(vc, from: source, forSelection: false, forBar2Anchor: true)
    }

    @objc private func handleTimerFinished() {
        if !isTimerBarVisible {
            setTimerBarVisible(true, animated: true)
        } else {
            layoutTimerBar(animated: true)
        }
    }

    // MARK: - V100 (#8): App-Style Speech-Bubble Popover for Deleting a Dynamic Curve / Elbow Point

    private func promptDeleteDynamicPoint(strokeID: UUID, handleIndex: Int, sourcePoint: CGPoint) {
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        selectionOverlay.tappedDynamicPointIndex = handleIndex
        selectionOverlay.setNeedsDisplay()

        let panel = DynamicPointDeletePopoverViewController()
        panel.onFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        panel.onCancelDelete = { [weak self] in
            self?.selectionOverlay.tappedDynamicPointIndex = nil
            self?.selectionOverlay.setNeedsDisplay()
        }
        panel.onConfirmDelete = { [weak self] in
            guard let self else { return }
            self.selectionOverlay.tappedDynamicPointIndex = nil
            guard let idx = self.indexOfStroke(withID: strokeID),
                  var shape = self.page.strokes[idx].shape else {
                self.selectionOverlay.setNeedsDisplay()
                return
            }
            let before = self.page.strokes
            if shape.kind == .dynamicCurve, shape.vertices.count >= 3,
               shape.vertices.indices.contains(handleIndex) {
                shape.vertices.remove(at: handleIndex)
                shape.start = shape.vertices.first ?? shape.start
                shape.end = shape.vertices.last ?? shape.end
                self.page.strokes[idx].setShape(shape)
                self.commitSelectionMutation(before)
            } else if shape.kind == .dynamicElbow,
                      let reduced = DynamicCurveGeometry.removeElbowGrip(
                          corners: shape.vertices, gripIndex: handleIndex) {
                shape.vertices = reduced
                shape.start = reduced.first ?? shape.start
                shape.end = reduced.last ?? shape.end
                self.page.strokes[idx].setShape(shape)
                self.commitSelectionMutation(before)
            }
            self.updateSelectionOverlay()
        }
        showPenPanel(panel, from: selectionOverlay, forSelection: true,
                     anchorPointInSelf: sourcePoint)
    }

    private func handleTextDockControl(_ control: TextDockView.Control,
                                       from source: UIView, fromPencil: Bool) {
        guard activePencil == nil else { return }
        interactionFeedback(source, pencil: fromPencil)
        // V91 (#15): Pin button is a direct immediate toggle (no popover).
        if control == .pin {
            if penPanel != nil { closePenPanel(animated: true) }
            isTextToolPinned.toggle()
            refreshTextDock()
            return
        }
        if activeTextPopoverControl == control && penPanel != nil {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        activeTextPopoverControl = control
        refreshTextDock()

        switch control {
        case .fontFamily:
            let vc = TextFontFamilyPopoverViewController(
                selectedFamily: activeTextFormatting.fontFamily,
                defaultFamily: TextToolPreferences.shared.defaultFormatting.fontFamily)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectFont = { [weak self] fam in
                self?.applyBoxWideTextFormattingChange { $0.fontFamily = fam }
            }
            vc.onResetFont = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.fontFamily
                self?.applyBoxWideTextFormattingChange { $0.fontFamily = def }
            }
            vc.onFontListChanged = { [weak self] in
                self?.refreshTextDock()
            }
            showPenPanel(vc, from: source)

        case .fontSize:
            let vc = TextFontSizePopoverViewController(
                fontSize: activeTextFormatting.fontSize,
                defaultSize: TextToolPreferences.shared.defaultFormatting.fontSize)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeSize = { [weak self] sz in
                self?.applyBoxWideTextFormattingChange { $0.fontSize = sz }
            }
            vc.onResetSize = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.fontSize
                self?.applyBoxWideTextFormattingChange { $0.fontSize = def }
            }
            showPenPanel(vc, from: source)

        case .color:
            let pal = PenPaletteViewController(
                family: .main, store: penSettings,
                addingFromDock: false,
                initialColorHex: activeTextFormatting.colorHex)
            pal.customTitle = "Farbe"
            pal.hideSettingsButton = true
            pal.singleResetTitle = "Farbe zurücksetzen"
            pal.isSingleResetEnabled = { [weak self] in
                guard let self else { return false }
                return self.activeTextFormatting.colorHex !=
                    TextToolPreferences.shared.defaultFormatting.colorHex
            }
            pal.onSingleReset = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.colorHex
                self?.applyTextColorChange(def)
            }
            pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            pal.onSelectionColor = { [weak self] hex in
                self?.applyTextColorChange(hex)
            }
            showPenPanel(pal, from: source)

        case .boxStyle:
            let vc = TextBoxStylePopoverViewController(formatting: activeTextFormatting,
                                                       penStore: penSettings)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeBoxStyle = { [weak self] style in
                self?.applyBoxWideTextFormattingChange { $0.boxStyle = style }
            }
            vc.onResetBoxStyle = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.boxStyle
                self?.applyBoxWideTextFormattingChange { $0.boxStyle = def }
            }
            showPenPanel(vc, from: source)

        case .alignment:
            let vc = TextAlignmentPopoverViewController(alignment: activeTextFormatting.alignment)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectAlignment = { [weak self] mode in
                self?.applyBoxWideTextFormattingChange { $0.alignment = mode }
            }
            showPenPanel(vc, from: source)

        case .lineSpacing:
            let vc = TextLineSpacingPopoverViewController(
                lineSpacing: activeTextFormatting.lineSpacing,
                defaultLineSpacing: TextToolPreferences.shared.defaultFormatting.lineSpacing)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeLineSpacing = { [weak self] spacing in
                self?.applyBoxWideTextFormattingChange { $0.lineSpacing = spacing }
            }
            vc.onResetLineSpacing = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.lineSpacing
                self?.applyBoxWideTextFormattingChange { $0.lineSpacing = def }
            }
            showPenPanel(vc, from: source)

        case .formatting:
            let states = currentEditorFormatStates()
            let vc = TextFormattingPopoverViewController(
                bold: states.bold, italic: states.italic,
                underline: states.underline, strikethrough: states.strikethrough)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onToggleFlag = { [weak self] flag, enabled in
                self?.applyFormatFlagToggle(flag, enabled: enabled)
            }
            showPenPanel(vc, from: source)

        case .pin:
            break
        }
    }

    private func createAndEditTextBox(at screenPoint: CGPoint) {
        commitActiveTextEditing(returnIfUnpinned: false)
        clearSelection()
        let before = page.strokes
        let tapNorm = normalized(screenPoint)
        let (rect, clampedAnchorX) = TextBoxGeometry.initialCreationRect(
            anchorNormalized: tapNorm, formatting: activeTextFormatting)
        let data = TextBoxData(text: "", formatting: activeTextFormatting)
        // V91 (#39): If created inside an unfolded Sticky Note, attach as child!
        let parentNoteID: UUID? = noteIndices.reversed().first(where: { index in
            page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                !page.strokes[index].noteCollapsed &&
                StickyNoteGeometry.contains(tapNorm, note: page.strokes[index])
        }).map { page.strokes[$0].id }
        let stroke = TextBoxGeometry.make(rect: rect, data: data, noteParent: parentNoteID)
        page.strokes.append(stroke)
        rebuildStrokeIndex()
        editingTextBeforeStrokes = before
        textEditorIsAutoGrowing = true
        textEditorAnchorPointNorm = CGPoint(x: clampedAnchorX, y: rect.minY)
        // V92 Red Pin: Remember pinned creation flow across `.textEdit` -> `.textBoxEdit`!
        returnToTextToolWhenCleared = isTextToolPinned
        beginEditingTextStroke(withID: stroke.id, newlyCreated: true, tapScreenPoint: nil)
    }

    private func beginEditingTextStroke(withID id: UUID, newlyCreated: Bool,
                                        tapScreenPoint: CGPoint? = nil) {
        if editingTextStrokeID == id { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        guard let idx = indexOfStroke(withID: id), page.strokes[idx].isText,
              let data = page.strokes[idx].textData else { return }
        // Keep clean selection state in Mode 1 ("Text bearbeiten"): solid border + Selection Bar.
        if penSelectionOnly && penPanel != nil { closePenPanel(animated: false) }
        if !newlyCreated {
            editingTextBeforeStrokes = page.strokes
            textEditorIsAutoGrowing = false
        }
        editingTextStrokeID = id
        editingTextWasNewlyCreated = newlyCreated
        activeTextFormatting = data.formatting
        activeTypingFormatting = data.formatting
        TextToolPreferences.shared.formatting = data.formatting

        // Enter Mode 1 ("Text bearbeiten"): solid frame + Selection Bar, no handles/rotation.
        selectedIDs = [id]
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        textSelectionMode = .textEdit
        selectionPath = TextBoxGeometry.corners(of: page.strokes[idx])

        // V92: Creating (or opening) a text box from `.text` ALWAYS switches active tool
        // to `.lasso` in `.textEdit` mode (preserving `isTextToolPinned` & `returnToTextToolWhenCleared`!).
        if preparedTool == .text {
            select(.lasso, keepActiveTextEdit: true)
        } else {
            refreshTextDock()
        }

        // V92 Unified Layer 1: Hide the committed text box from Layer 1 tiles while
        // inline `UITextView` edits it cleanly on top!
        let refRect = referenceDirtyRect(for: [page.strokes[idx]])
        syncProjectionHiddenStrokeIDs(dirtyRects: refRect.isNull ? nil : [refRect],
                                      allowsHighResolutionRefresh: true)
        pencilKitProjection.refreshCrispObjects(scope: .foreground, contentChanged: true)

        syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: false)
        textEditorContainer.isHidden = false
        insertSubview(textEditorContainer, belowSubview: selectionOverlay)
        bringSubviewToFront(selectionBar)
        if !floatingBar.isHidden { bringSubviewToFront(floatingBar) }
        if penPanel != nil { bringSubviewToFront(penBubble) }
        bringSubviewToFront(barContainer)
        bringSubviewToFront(hoverOverlay)
        layoutActiveTextEditor()
        updateSelectionOverlay()

        textEditorView.becomeFirstResponder()

        // Place caret at exact tapped location (or end of text if no tap point).
        let textLen = (textEditorView.text as NSString).length
        if let tapPoint = tapScreenPoint, textLen > 0 {
            let localInText = textEditorView.convert(tapPoint, from: self)
            if let pos = textEditorView.closestPosition(to: localInText) {
                let offset = textEditorView.offset(from: textEditorView.beginningOfDocument, to: pos)
                textEditorView.selectedRange = NSRange(location: max(0, min(textLen, offset)), length: 0)
            }
        } else {
            textEditorView.selectedRange = NSRange(location: textLen, length: 0)
        }
        ensureEditingTextBoxVisibleAboveKeyboard(animated: true)
    }

    private func syncLiveTextEditorStyle(from stroke: InkStroke, preserveRange: Bool) {
        guard let data = stroke.textData else { return }
        let fmt = data.formatting
        let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
        let st = fmt.boxStyle

        if st.isNone {
            textEditorContainer.backgroundColor = .clear
            textEditorContainer.layer.cornerRadius = 0
            textEditorContainer.layer.borderWidth = 0
            textEditorContainer.layer.borderColor = nil
            textEditorContainer.layer.shadowOpacity = 0
            textEditorContainer.layer.shadowRadius = 0
        } else {
            let box = TextBoxGeometry.boxTransform(of: stroke, in: pageFrame)
            let boxSize = CGSize(width: max(36, box.width), height: max(28, box.height))
            if let bgHex = st.backgroundColorHex, st.effectiveBackgroundAlpha > 0.001 {
                textEditorContainer.backgroundColor = PenPalette.color(bgHex)
                    .withAlphaComponent(st.effectiveBackgroundAlpha)
            } else {
                textEditorContainer.backgroundColor = .clear
            }
            textEditorContainer.layer.cornerRadius = TextBoxGeometry.resolvedCornerRadius(
                for: st, boxSize: boxSize, scale: scale)
            let hasBorder = st.borderColorHex != nil && st.borderWidthPt > 0 && st.effectiveBorderAlpha > 0.001
            textEditorContainer.layer.borderWidth = hasBorder ? (st.borderWidthPt * scale) : 0
            textEditorContainer.layer.borderColor = hasBorder
                ? PenPalette.color(st.borderColorHex!).withAlphaComponent(st.effectiveBorderAlpha).cgColor
                : nil
            textEditorContainer.layer.shadowColor = UIColor.black.cgColor
            textEditorContainer.layer.shadowOpacity = st.hasShadow ? 0.16 : 0
            textEditorContainer.layer.shadowRadius = st.hasShadow ? 8 * scale : 0
            textEditorContainer.layer.shadowOffset = CGSize(width: 0, height: 3 * scale)
        }

        let previousRange = textEditorView.selectedRange
        let attr = data.attributedString(scale: scale)
        textEditorLastAppliedScale = scale
        textEditorView.attributedText = attr
        textEditorView.typingAttributes = TextToolPreferences.attributes(
            for: activeTypingFormatting, scale: scale)
        textEditorView.textAlignment = fmt.alignment.nsAlignment
        let len = (textEditorView.text as NSString).length
        if preserveRange {
            let safeLoc = max(0, min(previousRange.location, len))
            let safeLen = max(0, min(previousRange.length, len - safeLoc))
            textEditorView.selectedRange = NSRange(location: safeLoc, length: safeLen)
        } else {
            textEditorView.selectedRange = NSRange(location: len, length: 0)
        }
    }

    private func recomputeEditingTextBoxGeometry() {
        guard let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              var data = page.strokes[idx].textData else { return }
        data.syncFromAttributedText(textEditorView.attributedText ?? NSAttributedString())
        page.strokes[idx].textData = data
        if textEditorIsAutoGrowing {
            let grown = TextBoxGeometry.autoGrowingRect(
                anchorX: textEditorAnchorPointNorm.x,
                topY: textEditorAnchorPointNorm.y,
                data: data)
            page.strokes[idx] = TextBoxGeometry.updatingRect(grown, on: page.strokes[idx])
        } else {
            page.strokes[idx] = TextBoxGeometry.updatingHeight(
                of: page.strokes[idx], anchorBottom: shouldAnchorTextBoxBottom)
        }
        selectionPath = TextBoxGeometry.corners(of: page.strokes[idx])
        updateSelectionOverlay()
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
    }

    private func layoutActiveTextEditor() {
        guard let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              let data = page.strokes[idx].textData else { return }
        let pf = pageFrame
        let scale = max(0.25, pf.width / TextBoxGeometry.referenceWidth)
        let box = TextBoxGeometry.boxTransform(of: page.strokes[idx], in: pf)

        textEditorContainer.transform = .identity
        textEditorContainer.bounds = CGRect(
            origin: .zero,
            size: CGSize(width: max(36, box.width), height: max(28, box.height)))
        textEditorContainer.center = box.center
        textEditorContainer.transform = CGAffineTransform(rotationAngle: box.angle)

        // Uniform 4-side padding matching Core Graphics TextBoxGeometry.draw pixel-for-pixel!
        let inset = TextBoxGeometry.uniformInsetRef(for: data.formatting) * scale
        textEditorView.frame = CGRect(
            x: inset, y: inset,
            width: max(16, textEditorContainer.bounds.width - inset * 2),
            height: max(16, textEditorContainer.bounds.height - inset * 2))

        // Refresh font scale cleanly ONLY when canvas zoom actually changed and
        // never mid-IME/autocorrect composition (protects umlauts/Scribble!).
        if abs(scale - textEditorLastAppliedScale) > 0.01 && textEditorView.markedTextRange == nil {
            let prevRange = textEditorView.selectedRange
            textEditorLastAppliedScale = scale
            textEditorView.attributedText = data.attributedString(scale: scale)
            textEditorView.typingAttributes = TextToolPreferences.attributes(
                for: activeTypingFormatting, scale: scale)
            let len = (textEditorView.text as NSString).length
            let loc = max(0, min(prevRange.location, len))
            let rLen = max(0, min(prevRange.length, len - loc))
            textEditorView.selectedRange = NSRange(location: loc, length: rLen)
        }
    }

    private func commitActiveTextEditing(returnIfUnpinned: Bool,
                                         enterTextBoxEditOnCommit: Bool = false) {
        guard let id = editingTextStrokeID else { return }
        let before = editingTextBeforeStrokes
        let wasNew = editingTextWasNewlyCreated
        let attributedSnapshot = textEditorView.attributedText ?? NSAttributedString()
        let finalText = attributedSnapshot.string
        let editRefRect: CGRect = indexOfStroke(withID: id).map {
            referenceDirtyRect(for: [page.strokes[$0]])
        } ?? .null

        editingTextStrokeID = nil
        editingTextBeforeStrokes = nil
        editingTextWasNewlyCreated = false
        textEditorIsAutoGrowing = false
        textEditorView.resignFirstResponder()
        textEditorContainer.isHidden = true
        textEditorContainer.transform = .identity

        let trimmed = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        var keptBoxID: UUID?
        if let idx = indexOfStroke(withID: id) {
            if trimmed.isEmpty {
                page.strokes.remove(at: idx)
                rebuildStrokeIndex()
                syncProjectionHiddenStrokeIDs(dirtyRects: editRefRect.isNull ? nil : [editRefRect],
                                              allowsHighResolutionRefresh: false)
                if !wasNew, let before {
                    commitSelectionMutation(before)
                } else {
                    pencilKitModelRevision &+= 1
                    pencilKitProjection.setCommitted(displayedPencilKitStrokes(),
                                                     revision: pencilKitModelRevision,
                                                     force: true,
                                                     dirtyRects: editRefRect.isNull ? nil : [editRefRect],
                                                     preserveUnaffectedTiles: !editRefRect.isNull,
                                                     allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    inkLayerCount = page.strokes.count
                }
            } else {
                var data = page.strokes[idx].textData ??
                    TextBoxData(text: finalText, formatting: activeTextFormatting)
                data.syncFromAttributedText(attributedSnapshot)
                page.strokes[idx].textData = data
                page.strokes[idx].appearance.color = data.formatting.colorHex
                page.strokes[idx] = TextBoxGeometry.updatingHeight(of: page.strokes[idx])
                keptBoxID = id
                let finalRefRect = referenceDirtyRect(for: [page.strokes[idx]])
                var dirtyRects: [CGRect] = []
                if !editRefRect.isNull && !editRefRect.isEmpty { dirtyRects.append(editRefRect) }
                if !finalRefRect.isNull && !finalRefRect.isEmpty { dirtyRects.append(finalRefRect) }
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                              allowsHighResolutionRefresh: false)
                if let before, before != page.strokes {
                    commitSelectionMutation(before)
                } else {
                    pencilKitModelRevision &+= 1
                    pencilKitProjection.setCommitted(displayedPencilKitStrokes(),
                                                     revision: pencilKitModelRevision,
                                                     force: true,
                                                     dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                                     preserveUnaffectedTiles: !dirtyRects.isEmpty,
                                                     allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    inkLayerCount = page.strokes.count
                }
            }
        } else {
            syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: true)
        }

        // V92 Two-Step Tap-Outside:
        // - If non-empty & `enterTextBoxEditOnCommit`: transition smoothly from `.textEdit` -> `.textBoxEdit`!
        // - If empty (deleted) & Red Pin is active: return immediately to `.text` tool!
        if enterTextBoxEditOnCommit, let keptBoxID, indexedStroke(withID: keptBoxID) != nil {
            if penSelectionOnly && penPanel != nil { closePenPanel(animated: false) }
            enterTextBoxEdit(for: keptBoxID)
            return
        }

        // Clear the Mode 1 selection frame cleanly.
        if textSelectionMode == .textEdit {
            selectedIDs.removeAll()
            selectionPath.removeAll()
            textSelectionMode = .none
            selectionResize = false
            updateSelectionOverlay()
        }

        if enterTextBoxEditOnCommit && keptBoxID == nil && returnToTextToolWhenCleared && isTextToolPinned {
            returnToTextToolPreservingPin()
            return
        }

        if returnIfUnpinned && !isTextToolPinned && preparedTool == .text {
            restoreToolAfterTextTool()
        }
    }

    private func restoreToolAfterTextTool() {
        if let prevPrepared = preparedBeforeTextTool, prevPrepared != .text,
           prevPrepared != .images, prevPrepared != .stickers,
           let button = preparedButtons.first(where: { $0.0 == prevPrepared })?.1 {
            selectPrepared(prevPrepared, from: button, userInitiated: false)
        } else {
            select(toolBeforeTextTool)
        }
    }

    // MARK: - V89 Keyboard Auto-Pan (PAN ONLY — NEVER ZOOM!)

    @objc private func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard let info = notification.userInfo,
              let endFrameScreen = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
            return
        }
        // V96 (#6): Ignore empty/zero frames (e.g. Scribble / hardware keyboard),
        // convert properly from screen -> window -> self, and ONLY treat genuinely
        // bottom-docked keyboards as overlapping the bottom of the canvas.
        let overlap: CGFloat
        if endFrameScreen.isNull || endFrameScreen.isEmpty ||
           endFrameScreen.width < 1 || endFrameScreen.height < 1 {
            overlap = 0
        } else {
            let endFrameInWindow: CGRect
            if let window {
                endFrameInWindow = window.convert(endFrameScreen, from: nil)
            } else {
                endFrameInWindow = endFrameScreen
            }
            let endFrameLocal = convert(endFrameInWindow, from: window)
            let clipped = endFrameLocal.intersection(bounds)
            let touchesBottom = !clipped.isNull && !clipped.isEmpty &&
                endFrameLocal.maxY >= bounds.maxY - 24
            let dockedWidth = endFrameLocal.width >= bounds.width * 0.70
            overlap = (touchesBottom && dockedWidth && clipped.height > 20) ? clipped.height : 0
        }
        activeKeyboardHeight = overlap
        let currentZoom = min(max(1, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let updatedInsets = restingFingerScrollViewInsets(for: currentZoom)
        syncingFingerScrollView = true
        fingerScrollView.contentInset = updatedInsets
        syncingFingerScrollView = false
        if editingTextStrokeID != nil && overlap > 0 {
            ensureEditingTextBoxVisibleAboveKeyboard(animated: true)
        }
        if !selectedIDs.isEmpty { layoutSelectionControls() }
        if penPanel != nil { layoutPenPanel(animated: true) }
    }

    @objc private func handleKeyboardWillHide(_ notification: Notification) {
        guard activeKeyboardHeight > 0 else { return }
        activeKeyboardHeight = 0
        settleFingerScrollViewInsets(animated: true)
        if !selectedIDs.isEmpty { layoutSelectionControls() }
        if penPanel != nil { layoutPenPanel(animated: true) }
    }

    /// Pans `fingerScrollView` vertically ONLY (never changing zoom!) so the active
    /// text box stays comfortably visible above the software keyboard without
    /// overshooting or pushing zoomed-in boxes above the top of the canvas.
    private func ensureEditingTextBoxVisibleAboveKeyboard(animated: Bool) {
        guard let id = editingTextStrokeID,
              let idx = indexOfStroke(withID: id),
              activeKeyboardHeight > 0,
              !textEditorContainer.isHidden,
              pageSize.width > 0, canvasRect.height > 0 else { return }
        // V96 (#6): Measure directly from authoritative model geometry in `pageFrame`
        // (idempotent across repeated keyboard notifications and mid-animation states),
        // and clamp upward shift so zoomed-in tall boxes NEVER fly above `canvasRect.minY`.
        let box = TextBoxGeometry.boxTransform(of: page.strokes[idx], in: pageFrame)
        let halfH = abs(cos(box.angle)) * box.height * 0.5 + abs(sin(box.angle)) * box.width * 0.5
        let boxMinY = box.center.y - halfH
        let boxMaxY = box.center.y + halfH

        let keyboardTop = bounds.maxY - activeKeyboardHeight
        let comfortMargin: CGFloat = 20
        let visibleBottomLimit = keyboardTop - comfortMargin
        let safeTopY = canvasRect.minY + 18
        guard boxMaxY > visibleBottomLimit else { return }

        let rawShiftY = boxMaxY - visibleBottomLimit
        let maxShiftKeepingTopVisible = max(0, boxMinY - safeTopY)
        let shiftY = min(rawShiftY, maxShiftKeepingTopVisible)
        guard shiftY > 0.5 else { return }

        let currentZoom = min(max(1, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let insets = restingFingerScrollViewInsets(for: currentZoom)
        syncingFingerScrollView = true
        fingerScrollView.contentInset = insets
        syncingFingerScrollView = false
        let targetPanY = pan.y - shiftY
        let desiredOffset = CGPoint(
            x: pageSize.width * currentZoom / 2 - (canvasRect.width / 2 + pan.x),
            y: pageSize.height * currentZoom / 2 - (canvasRect.height / 2 + targetPanY))
        let clamped = clampedFingerOffset(desiredOffset, for: insets, zoomScale: currentZoom)
        if animated {
            UIView.animate(withDuration: 0.25, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                self.fingerScrollView.contentOffset = clamped
                self.adoptFingerScrollViewState(self.fingerScrollView, allowsHighResolutionRefresh: false)
            } completion: { [weak self] _ in
                guard let self else { return }
                self.adoptFingerScrollViewState(self.fingerScrollView, allowsHighResolutionRefresh: true)
            }
        } else {
            fingerScrollView.setContentOffset(clamped, animated: false)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        }
    }

    // MARK: - UITextViewDelegate

    func textViewDidChange(_ textView: UITextView) {
        guard textView === textEditorView else { return }
        recomputeEditingTextBoxGeometry()
        layoutActiveTextEditor()
        selectionBar.setColors(selectedColorsForSelectionBar())
        ensureEditingTextBoxVisibleAboveKeyboard(animated: true)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard textView === textEditorView,
              textView.markedTextRange == nil,
              let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              let data = page.strokes[idx].textData else { return }
        let sel = textView.selectedRange
        let totalLen = (data.text as NSString).length
        if sel.length == 0 {
            // Sync active typing formatting from the character immediately preceding the caret.
            var nextTyping = data.formatting
            if totalLen > 0 {
                let probeLoc = max(0, min(totalLen - 1, sel.location > 0 ? sel.location - 1 : 0))
                let probeRange = NSRange(location: probeLoc, length: 1)
                let flags = data.effectiveFlags(in: probeRange)
                nextTyping.isBold = flags.bold ?? data.formatting.isBold
                nextTyping.isItalic = flags.italic ?? data.formatting.isItalic
                nextTyping.isUnderline = flags.underline ?? data.formatting.isUnderline
                nextTyping.isStrikethrough = flags.strikethrough ?? data.formatting.isStrikethrough
                if let c = data.colorHexes(in: probeRange).first {
                    nextTyping.colorHex = c
                }
            }
            activeTypingFormatting = nextTyping
            activeTextFormatting.colorHex = nextTyping.colorHex
            let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
            textEditorView.typingAttributes = TextToolPreferences.attributes(
                for: activeTypingFormatting, scale: scale)
            refreshTextDock()
        } else {
            let colors = data.colorHexes(in: sel)
            if colors.count == 1, let single = colors.first {
                activeTextFormatting.colorHex = single
                refreshTextDock()
            }
        }
        // V92: Immediately reflect single, split, or multi-color text ranges on the Selection Bar color circle!
        selectionBar.setColors(selectedColorsForSelectionBar())
        // Keep open Format popover synchronized with mixed / uniform range states!
        if let formatVC = penPanel as? TextFormattingPopoverViewController {
            let states = currentEditorFormatStates()
            formatVC.updateStates(bold: states.bold, italic: states.italic,
                                  underline: states.underline, strikethrough: states.strikethrough)
        }
    }

    /// V91 (#32): Suppress ALL iPadOS floating text edit menus (Select, Select All,
    /// AutoFill, Look Up, Apple Intelligence / Writing Tools) inside active text boxes
    /// so our Selection Bar owns all editing cleanly.
    func textView(_ textView: UITextView,
                  editMenuForTextIn range: NSRange,
                  suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard textView === textEditorView else { return nil }
        return UIMenu(children: [])
    }
}

private final class NotebookTextView: UITextView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        false
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.remove(menu: .standardEdit)
        builder.remove(menu: .lookup)
        builder.remove(menu: .share)
        builder.remove(menu: .replace)
        builder.remove(menu: .format)
        builder.remove(menu: .textStyle)
        builder.remove(menu: .spelling)
        builder.remove(menu: .substitutions)
        builder.remove(menu: .transformations)
        builder.remove(menu: .speech)
    }
}

private final class TextEditorHostView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }
}

#if canImport(ImagePlayground)
@MainActor
@available(iOS 18.2, *)
private final class ImagePlaygroundBridge: NSObject, ImagePlaygroundViewController.Delegate {
    private let onCreate: (URL) -> Void
    private let onCancel: () -> Void

    init(onCreate: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onCreate = onCreate
        self.onCancel = onCancel
    }

    func imagePlaygroundViewController(_ imagePlaygroundViewController: ImagePlaygroundViewController,
                                       didCreateImageAt imageURL: URL) {
        imagePlaygroundViewController.dismiss(animated: true) { [onCreate] in
            onCreate(imageURL)
        }
    }

    func imagePlaygroundViewControllerDidCancel(_ imagePlaygroundViewController: ImagePlaygroundViewController) {
        imagePlaygroundViewController.dismiss(animated: true) { [onCancel] in
            onCancel()
        }
    }
}
#endif

/// Screen-space live ink rendered by NotebookView's original Core Graphics
/// renderer. It is never converted to PencilKit until Pencil lift.
