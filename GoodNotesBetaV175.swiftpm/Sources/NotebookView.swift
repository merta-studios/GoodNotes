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

    /// V99 (#7) / V103 (#15) / V105 (#22) / V109 (#11, #12): Active in-view full-screen modal overlay.
    var activeModalOverlay: UIView? {
        if let v = settingsModalOverlay, v.superview != nil { return v }
        if let v = exportModalOverlay, v.superview != nil { return v }
        if let v = pagesWindowOverlay, v.superview != nil { return v }
        if let v = moreTemplatesOverlay, v.superview != nil { return v }
        if let v = documentEditOverlay, v.superview != nil { return v }
        if let v = handwritingConvertOverlay, v.superview != nil { return v }
        if let v = createObjectOverlay, v.superview != nil { return v }
        if let v = imageCropOverlay, v.superview != nil { return v }
        if let v = screenshotOverlay, v.superview != nil { return v }
        return nil
    }

    /// V103 (#12/#13): Returns the currently presented bottom slide-in sheet (if any).
    /// Top popovers (`penBubble`, `popover`, `preparedPanel`, `arrowheadSheetBubble`) take
    /// priority over `sidebarSheetBubble` so a menu opened from inside the sheet sidebar
    /// receives all touches cleanly!
    var activeBottomSheetView: UIView? {
        if penPanel != nil && penBubble.isBottomSheet && !penBubble.isHidden {
            return penBubble
        }
        if openPopover != nil && popover.isBottomSheet && !popover.isHidden {
            return popover
        }
        if preparedPanelKind != nil && preparedPanel.isBottomSheet && !preparedPanel.isHidden {
            return preparedPanel
        }
        if arrowheadBarPopover != nil && !arrowheadSheetBubble.isHidden {
            return arrowheadSheetBubble
        }
        if isSidebarOpen && isSidebarBottomSheet && !sidebarSheetBubble.isHidden {
            return sidebarSheetBubble
        }
        return nil
    }

    /// V99 (#7) / V103 (#12): True whenever ANY large modal window, dimmed bottom sheet, or presented VC is active.
    var hasActiveModalWindow: Bool {
        if activeModalOverlay != nil { return true }
        if activeBottomSheetView != nil { return true }
        let host = hostViewController ?? window?.rootViewController
        if let presented = host?.presentedViewController, !presented.isBeingDismissed {
            return true
        }
        return false
    }

    // The opener wins the hit test while its window is open. A bubble can
    // overlap the same button (especially in the first layout after launch).
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // V154 (P6): An arrow bubble hosted ABOVE a modal overlay (the
        // template settings windows inside "Mehr Vorlagen") must still receive
        // its own touches — the modal-exclusive routing below would swallow
        // them. Only the bubble itself is exempted; everything else stays
        // locked to the modal.
        if penPanel != nil, !penBubble.isHidden, penBubble.frame.contains(point),
           activeModalOverlay != nil {
            let localBubble = penBubble.convert(point, from: self)
            return penBubble.hitTest(localBubble, with: event) ?? penBubble
        }
        // V99 (#7): While a large modal overlay is open, route ALL hit-tests exclusively
        // inside that modal so ZERO background bars, tools, or canvas can respond.
        if let modal = activeModalOverlay {
            let local = modal.convert(point, from: self)
            return modal.hitTest(local, with: event) ?? modal
        }
        // V103 (#12/#13): While a bottom slide-in sheet is open, dim everything outside
        // and block ALL background interaction until closed (tapping backdrop dismisses).
        if let sheet = activeBottomSheetView {
            if let submenu = activeSelectionSubmenuView, submenu.superview != nil, !submenu.isHidden {
                let subPt = submenu.convert(point, from: self)
                if submenu.bounds.contains(subPt) {
                    return submenu.hitTest(subPt, with: event) ?? submenu
                }
            }
            let localSheet = sheet.convert(point, from: self)
            if sheet.bounds.contains(localSheet) {
                return sheet.hitTest(localSheet, with: event) ?? sheet
            }
            if !sheetBackdropView.isHidden {
                return sheetBackdropView
            }
            return nil
        }
        if hasActiveModalWindow { return nil }
        if draggingFloating { return self } // No second control receives a drag's input.
        // V103 (#15): Route touches hitting an open Selection submenu flyout directly to it.
        if let submenu = activeSelectionSubmenuView, submenu.superview != nil, !submenu.isHidden {
            let subPt = submenu.convert(point, from: self)
            if submenu.bounds.contains(subPt) {
                return submenu.hitTest(subPt, with: event) ?? submenu
            }
        }
        var opener: UIView?
        if let kind = preparedPanelKind {
            opener = preparedButtons.first(where: { $0.0 == kind })?.1
        } else if penPanel != nil, penAnchorPointInSelf == nil, !penBubble.frame.contains(point) {
            opener = penSource
        }
        else if let kind = openPopover {
            switch kind {
            case .lasso: opener = lassoButton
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

    let upperBar = UIView()
    let lowerBar = UIView()
    let barContainer = BarContainerView()
    let floatingBar = TouchBlockingBarView()
    let modeButton = EraserModeButton(frame: .zero)
    let controlsButton = AccessoryButton(frame: .zero)
    let sizeButtons = [EraserSizeButton(index: 0, diameter: 28),
                               EraserSizeButton(index: 1, diameter: 50),
                               EraserSizeButton(index: 2, diameter: 80)]
    let popover = AccessoryBubble(frame: .zero)
    let penBubble = AccessoryBubble(frame: .zero)
    var penPanel: (UIViewController & BubbleHostedPanel)?
    weak var penSource: UIView?
    var outsidePopoverPendingOpenerTouches: [ObjectIdentifier: CGPoint] = [:]
    var penSelectionOnly = false
    weak var closingPenView: UIView?
    var penBubbleEpoch = 0
    let popoverTitle = UILabel()
    let popoverClose = GlassCloseButton(frame: .zero)
    let popoverBack = GlassBackButton(frame: .zero)
    let lassoModeChoices = [LassoModeChoice(mode: .freehand),
                                    LassoModeChoice(mode: .rectangle)]
    let lassoFilterHeading = UILabel()
    let lassoFilterLabel = UILabel()
    let lassoFilterIcon = UIImageView()
    let lassoFilterSwitch = PencilSwitch()
    let noteLassoLabel = UILabel()
    let noteLassoIcon = UIImageView()
    let noteLassoSwitch = PencilSwitch()
    let noteLassoRow = UIView()
    let imageLassoLabel = UILabel()
    let imageLassoIcon = UIImageView()
    let imageLassoSwitch = PencilSwitch()
    let imageLassoRow = UIView()
    let textLassoLabel = UILabel()
    let textLassoIcon = UIImageView()
    let textLassoSwitch = PencilSwitch()
    let textLassoRow = UIView()
    let extraLassoLabels = (0..<3).map { _ in UILabel() }
    let extraLassoIcons = (0..<3).map { _ in UIImageView() }
    let extraLassoSwitches = (0..<3).map { _ in PencilSwitch() }
    let extraLassoRows = (0..<3).map { _ in UIView() }
    let extraEraserLabels = (0..<3).map { _ in UILabel() }
    let extraEraserIcons = (0..<3).map { _ in UIImageView() }
    let extraEraserSwitches = (0..<3).map { _ in PencilSwitch() }
    let extraEraserRows = (0..<3).map { _ in UIView() }
    let lassoFilterHoverRow = UIView()
    let lassoResetButton = RoundedActionButton(frame: .zero)
    let filterHeading = UILabel()
    let filterLabel = UILabel()
    let filterIcon = UIImageView()
    let filterSwitch = PencilSwitch()
    let filterHoverRow = UIView()
    let autoHoverRow = UIView()
    let filterHint = UILabel()
    let settingsDivider = UIView()
    let clearPageButton = RoundedActionButton(frame: .zero)
    let autoLabel = UILabel()
    let autoSwitch = PencilSwitch()
    let resetEraserButton = RoundedActionButton(frame: .zero)
    let squeezeRing = EmptyRadialBar(frame: .zero)
    var squeezeArmed = false
    let preparedPanel = AccessoryBubble(frame: .zero)
    let preparedPanelTitle = UILabel()
    let preparedPanelClose = GlassCloseButton(frame: .zero)
    let preparedPanelBack = GlassBackButton(frame: .zero)
    let preparedPanelAdd = GlassIconButton(systemName: "plus", accessibilityLabel: "Bild hinzufügen", pointSize: 14.5)
    // V100 (#5): Proportionally sized icons inside compact 42×42 Liquid Glass header buttons.
    let preparedPanelSettings = GlassIconButton(systemName: "slider.horizontal.3", accessibilityLabel: "Bild-Einstellungen", pointSize: 13.5)
    let imagePickerGrid = ImagePickerGridView(frame: .zero)
    let imageSettingsView = ImageToolSettingsView(frame: .zero)
    let objectsBrowserView = ObjectsBrowserView(frame: .zero)
    let objectsSettingsView = ObjectsSettingsView(frame: .zero)
    var showingImageSettings = false
    var showingObjectsSettings = false
    var preparedPanelKind: PreparedTool?
    var pendingImageAnchorScreen: CGPoint?
    var systemImageImportDelivered = false
    var activeImagePlaygroundDelegate: AnyObject?
    weak var screenshotOverlay: ScreenshotOverlayView?
    weak var imageCropOverlay: ImageCropOverlayView?
    weak var createObjectOverlay: CreateObjectOverlayView?
    var lastCanvasSnapFeedbackTime: TimeInterval = 0
    var toolBeforePreparedPanel: DrawingTool = .fineliner
    var preparedBeforePreparedPanel: PreparedTool?
    let undoTimeline = UndoTimelineView(frame: .zero)
    var scrubStart: CGPoint = .zero
    var scrubCount = 0
    var scrubTravel: CGFloat = 0
    var scrubOriginal: [InkStroke]?
    var restoringHistoryBar = false
    var scrubIsPencil = false
    var scrubRedoMode = false
    var scrubRailFrame: CGRect = .zero
    var scrubUndoFrame: CGRect = .zero
    var scrubRedoFrame: CGRect = .zero
    let modeChoices = EraserMode.allCases.map { EraserModeChoice(mode: $0) }
    let eraserModeDescription = UILabel()
    enum PopoverKind: Equatable { case modes, controls, lasso, laser }
    var lassoItems: [UIView] {
        // Do not concatenate arrays of mixed UIKit subclasses in a single
        // expression: Swift Playgrounds times out on the type inference here.
        var items: [UIView] = []
        for choice in lassoModeChoices { items.append(choice) }
        items.append(lassoFilterHeading)
        items.append(lassoFilterLabel)
        items.append(lassoFilterSwitch)
        items.append(lassoFilterHoverRow)
        items.append(lassoFilterIcon)
        for label in extraLassoLabels { items.append(label) }
        for icon in extraLassoIcons { items.append(icon) }
        for toggle in extraLassoSwitches { items.append(toggle) }
        for row in extraLassoRows { items.append(row) }
        items += [noteLassoLabel, noteLassoIcon, noteLassoSwitch, noteLassoRow,
                  imageLassoLabel, imageLassoIcon, imageLassoSwitch, imageLassoRow,
                  textLassoLabel, textLassoIcon, textLassoSwitch, textLassoRow,
                  lassoResetButton]
        return items
    }
    var settingsItems: [UIView] {
        var items: [UIView] = [filterHeading, filterLabel, filterIcon, filterSwitch,
            filterHoverRow, filterHint, settingsDivider, clearPageButton,
            autoLabel, autoSwitch, autoHoverRow, resetEraserButton]
        for label in extraEraserLabels { items.append(label) }
        for icon in extraEraserIcons { items.append(icon) }
        for toggle in extraEraserSwitches { items.append(toggle) }
        for row in extraEraserRows { items.append(row) }
        return items
    }
    var openPopover: PopoverKind?
    let historyBar = HistoryBarView()
    let undoButton = HistoryButton(type: .custom)
    let redoButton = HistoryButton(type: .custom)
    let upperShape = CAShapeLayer()
    let lowerShape = CAShapeLayer()
    /// V170 (#16): Horizontally scrollable & drag-reorderable Bar 1 document/placeholder tabs.
    struct Bar1TabItem {
        let id: UUID
        var title: String
        var pages: [NotebookPage]
        var activePageIndex: Int
        var undoStack: [HistoryEntry]
        var redoStack: [HistoryEntry]
        var pan: CGPoint
        var zoom: CGFloat
    }
    let bar1TabsScrollView = ButtonScrollView()
    var activeBar1TabID: UUID = UUID()
    var bar1Tabs: [Bar1TabItem] = []
    var bar1TabViews: [Bar1TabControl] = []
    var bar1TabDividers: [UIView] = []
    var bar1TabReorderRecognizer: UILongPressGestureRecognizer?
    var bar1DraggingTabIndex: Int?
    var bar1TabDragStartOffsetX: CGFloat = 0
    var bar1TabCanvasFeedbackStorage: UIFeedbackGenerator?
    var tableDeleteHapticActive = false
    var lastNonEraserPencilEndTime: CFTimeInterval = 0
    var hoverRevealWorkItem: DispatchWorkItem?
    var lastAirborneHoverPoint: CGPoint?
    var lastAirborneHoverTime: CFTimeInterval = 0
    var airborneHoverSpeedPtPerSec: CGFloat = 0
    /// V102 (#14) / V103 (#3): Unified horizontal ButtonScrollView & edge dividers for Bar 2.
    let bar2ScrollView = ButtonScrollView()
    let bar2CompactLeftDivider = UIView()
    let bar2CompactRightDivider = UIView()
    var isBar2CompactScroll = false
    /// V102 (#15) / V103 (#3/#5): Unified white sticky top bar hosting Undo/Redo | Bar 3.
    let compactStickyBar3 = CompactStickyBarView()
    let compactStickyShape = CAShapeLayer()
    let compactStickyBorder = CAShapeLayer()
    let compactStickyScroll = ButtonScrollView()
    let compactStickyScrollMask = CAShapeLayer()
    let compactStickyDivider = UIView()
    var compactStickyActive = false
    var savedDockBeforeCompact: DockEdge?
    var dockHoldRecognizer: DockDragRecognizer?
    weak var historyScrubRecognizer: HistoryScrubRecognizer?
    var historyScrubWasCompactSticky = false
    /// V103 (#10): Internal scroll view inside Bar 3 allowing smooth vertical scrolling
    /// when side-docked in low-height windows while keeping dock dragging intact.
    let floatingBarScroll = ButtonScrollView()
    var floatingBarScrollStartOffset: CGPoint = .zero
    var penColorsScrollStartOffset: CGPoint = .zero
    /// V104 (#3): Timestamp of most recent Bar 2 / Bar 3 scroll motion to suppress accidental haptics.
    var lastToolbarScrollTime: TimeInterval = 0
    /// V104 (#8/#9/#16): White selection tiles behind Add Page, More (`…`), and Zoom View in Bar 2.
    let addPageSelectedTile = UIView()
    let moreSelectedTile = UIView()
    let zoomViewSelectedTile = UIView()
    /// V104 (#16): Complete Zoom View Mode ("Zoom Ansicht Modus") state & UI overlays.
    var isZoomViewActive = false
    var zoomViewState = ZoomViewState()
    let zoomOverviewOverlay = ZoomOverviewOverlayView(frame: .zero)
    let zoomViewPanel = ZoomViewPanelView(frame: .zero)
    var isZoomAreaDrawing = false
    /// V153: one-shot retry flag — a stroke-end box-visibility correction that
    /// was briefly blocked by a transient motion state retries once after it
    /// lands instead of being silently skipped.
    var zoomBoxVisibilityRetryPending = false
    var zoomSliceInFlight = false
    var zoomSliceNeedsFollowUp = false
    var lastZoomBluePreviewRefreshTime: CFTimeInterval = 0
    var zoomSliceWorkItem: DispatchWorkItem?
    var lastZoomEraseRefreshTime: TimeInterval = 0
    var zoomSliceRequestToken: UInt64 = 0
    var hasInitializedZoomPanelHeights = false
    /// V116 (#7): Session-only — first Zoom View activation jumps to max magnification,
    /// later activations restore the user's zoom (never written to app data).
    /// V152 (P2 #7): The first activation after launch instead derives a two-line zoom
    /// from the current template; the session zoom itself is still never persisted.
    var hasZoomViewBeenActivated = false
    /// V152 (P2 #4): Width (doc-normalized) of the page the return lines currently
    /// belong to. Same width on navigation -> the lines stay; different width -> reset.
    var lastReturnLineTemplateKey: String = ""
    var zoomAreaSettleLink: CADisplayLink?
    /// V116 (#7): Unrestricted (un-rubber-banded) box origin during an active finger gesture,
    /// so the softened display value is never fed back into the gesture (same as the canvas).
    var zoomAreaGestureRect: CGRect?
    /// V116 (#7): Legal end position the release spring settles onto.
    var zoomAreaSettleTarget: CGRect?
    var zoomAreaSettleVelocity = CGPoint.zero
    var zoomAreaSettleWidthVelocity: CGFloat = 0
    var zoomAreaSettleLastTime: CFTimeInterval = 0
    var zoomAreaPinchAnchor = CGPoint(x: 0.5, y: 0.5)
    var zoomAreaReleaseVelocity = CGPoint.zero
    weak var fingerTapRecognizer: UITapGestureRecognizer?
    /// V103 (#12/#13): Full-screen dimmed blocking backdrop behind bottom slide-in sheets.
    let sheetBackdropView = UIView()
    /// V103 (#13): Bottom-sheet host for PagesSidebarView in compact widths.
    let sidebarSheetBubble = AccessoryBubble(frame: .zero)
    var sidebarPresentedAsSheet = false
    /// V109 (#12): Centered 4-column modal window host for PagesSidebarView when `Darstellung == .window`.
    var sidebarPresentedAsWindow = false
    var pagesWindowOverlay: UIView?
    var pagesWindowBackdrop: UIView?
    var pagesWindowPanel: UIView?
    /// V109 (#11): Large centered square `"Einstellungen"` modal window.
    var settingsModalOverlay: SettingsModalOverlayView?
    /// V175: Centered square `"Ausgewählte Seiten exportieren"` modal window.
    var exportModalOverlay: ExportPagesModalOverlayView?
    /// V103 (#15): Active floating side-flyout submenu ("Umwandeln" -> Text/Mathe) & Convert modal.
    weak var activeSelectionSubmenuView: UIView?
    var handwritingConvertOverlay: HandwritingConvertOverlayView?
    /// V102 (#16): Bottom-sheet host for `ArrowheadBarPopoverView` when window is very small.
    let arrowheadSheetBubble = AccessoryBubble(frame: .zero)
    let selectedTile = UIView()
    let penHoverFrame = UIView()
    let eraserHoverFrame = UIView()
    let bar2Left = ["Sidebar", "Search", "World", "ReadOnly"].map { _ in PreparedBarButton(frame: .zero) }
    let bar2Right = ["AddPage", "Share", "More"].map { _ in PreparedBarButton(frame: .zero) }
    let sidebarSelectedTile = UIView()
    let timerSelectedTile = UIView()
    let rulerSelectedTile = UIView()
    let timerBar = TimerBarView(frame: .zero)
    var isTimerBarVisible = false
    var animatingTimerBar = false
    /// V101 (#13): Screen-sticky translucent physical A5 Lineal (Ruler) overlay & gesture state.
    let rulerOverlay = RulerOverlayView(frame: .zero)
    var isRulerVisible = false
    var rulerGesture: RulerGestureRecognizer?
    var activeRulerGuide: RulerGuideSession?
    /// V101 (#7): Global Apple Pencil canvas lock preventing any accidental UI/scroll/zoom/ruler touch while drawing.
    var isPencilCanvasLocked = false
    let pagesSidebar = PagesSidebarView(frame: .zero)
    var isSidebarOpen = false
    var canvasLayoutSidebarWidth: CGFloat = -1
    let readOnlyLabel = UILabel()
    var isReadOnlyMode = false
    var animatingReadOnlyMode = false
    /// V107 (#2): Keep `historyBar` animating smoothly when Top Bars hide/show.
    var animatingTopBarsHidden = false
    /// V107 (#2 & #5): Preserve exact screen-space document origin across Top Bar / Sidebar transitions.
    enum ViewportShiftKind { case none, topBars, sidebar }
    var lastDocumentScreenOriginBeforeLayout: CGPoint?
    var pendingViewportShiftKind: ViewportShiftKind = .none
    var pendingChromeNativeAnimation = false
    weak var activeCapacitiveStylusTouch: UITouch?
    let normalOverflowButton = Bar2OverflowChevronButton(kindLabel: "Werkzeuge")
    let accessoryOverflowButton = Bar2OverflowChevronButton(kindLabel: "Zubehör")
    var activeTempNormalTool: Bar2NormalTool?
    var activeTempAccessories: [Bar2AccessoryTool] = []
    var tempOverflowAnimEpoch: UInt64 = 0
    var bar2ToolbarObserver: NSObjectProtocol?
    var settingsObserver: NSObjectProtocol?
    /// V105 (#24): When true, Bar 1, Bar 2, and Bar 3 slide completely off-screen leaving only
    /// a small round gray down-arrow reveal button at top-left (Home spot).
    var isTopBarsHidden = false
    var canvasLayoutTopBarsHidden = false
    var lastUsesBottomSheetPopovers = false
    let revealTopBarButton = AccessoryButton(frame: .zero)
    let shareSelectedTile = UIView()
    var penBar2Anchor = false
    /// V100 (#8): Optional explicit screen anchor point for speech-bubble popovers (e.g. Dynamic Point deletion).
    var penAnchorPointInSelf: CGPoint?
    var penPreferredEdge: DockEdge?
    var addPageOpenedFromSidebar = false
    var copiedPages: [NotebookPage] = []
    var copiedPagePasteboardGen: Int = -1
    static let copiedPagePasteboardType = "de.mertastudios.goodnotes.copied-page"

    // V96 (#12) & V97 (#15): Live Forms shape & dynamic line creation state
    weak var activeFormsTouch: UITouch?
    var formsDragStartScreen: CGPoint = .zero
    var formsDragCurrentScreen: CGPoint = .zero
    var formsHasDragged = false
    var formsPreviewStroke: InkStroke?
    var formsFreehandSamples: [StrokeSample] = []
    var formsFreehandParentNote: UUID?
    var formsFreehandStartTime: TimeInterval = 0

    // V97 (#15): Dynamic Curve / Elbow Edit-Points state & floating Arrowheads bar
    var dynamicPointInsertedInGesture = false
    var dynamicPreInsertBefore: [InkStroke]?
    var arrowheadBarPopover: ArrowheadBarPopoverView?
    var arrowheadBarAction: SelectionAction?
    weak var arrowheadBarAnchor: UIView?

    // V100 (#12): Overhauled Table draw, resize, divider-dot drag-to-delete, and move+leapfrog state
    weak var activeTableDrawTouch: UITouch?
    var tableDrawStartScreen: CGPoint = .zero
    var tableDrawCurrentScreen: CGPoint = .zero
    var tableDrawHasDragged = false
    weak var activeStickyNoteDrawTouch: UITouch?
    var stickyNoteDrawStartScreen: CGPoint = .zero
    var stickyNoteDrawCurrentScreen: CGPoint = .zero
    var stickyNoteDrawHasDragged = false
    weak var activeTableTouch: UITouch?
    var tableTouchDownScreen: CGPoint = .zero
    var tableTouchMoved = false
    var tableDragSession: TableDragSession?
    var tablePendingDeleteAxis: TableDividerDot.Axis?
    var tablePendingDeleteIndex: Int?
    /// V101 (#6b): Cell content stroke IDs temporarily moved in live vector overlay during 120 FPS table drags.
    var tableMovedCellIDs: Set<UUID> = []
    /// V102 (#5): Original Normal-Lasso path & table bounds captured on table drag start so
    /// moving a lassoed table translates its drawn lasso loop without turning it into a rectangle.
    var tableDragInitialSelectionPath: [CGPoint] = []
    var tableDragInitialBounds: CGRect = .zero
    var tableDragStartCellDirtyRect: CGRect = .null
    let tableOverflowBanner = UILabel()
    var tableOverflowTimer: Timer?

    // V96 (#8): Squeeze Bar circular Undo/Redo timeline scrub state
    var squeezeScrubOriginal: [InkStroke]?
    var squeezeScrubRedoMode = false
    var squeezeScrubStep = 0

    // V97 (#9): Sidebar 30% wider (~358 pt on landscape iPad vs 276 pt previously).
    var sidebarWidth: CGFloat {
        min(360, max(290, floor(bounds.width * 0.325)))
    }
    var isSidebarBottomSheet: Bool {
        pagesSidebar.displayMode != .window && (usesBottomSheetPopovers || bounds.width < 600)
    }
    var activeSidebarWidth: CGFloat {
        (isSidebarOpen && !isSidebarBottomSheet && !sidebarPresentedAsWindow) ? sidebarWidth : 0
    }
    var workspaceLeft: CGFloat { activeSidebarWidth }
    var workspaceWidth: CGFloat { max(1, bounds.width - workspaceLeft) }
    var workspaceMidX: CGFloat { workspaceLeft + workspaceWidth * 0.5 }
    let homeButton = PreparedBarButton(frame: .zero)
    let performanceDiagnostics = PerformanceDiagnostics()
    var renderQuality = RenderQualitySettings.default
    var diagnosticDisplayLink: CADisplayLink?
    var lastDiagnosticFrameTimestamp: CFTimeInterval?
    var diagnosticPanelVisible = false
    let lassoButton = ToolButton(type: .custom)
    let lassoChevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    var animatingLassoWidth = false
    var animatingLaserWidth = false
    var animatingToolRow = false
    var toolRowEpoch = 0
    var animatingSelectedTile = false
    let lassoDivider = UIView()
    let rightToolsDivider = UIView()
    let lassoHoverFrame = UIView()
    let penButton = ToolButton(type: .custom)
    let eraserButton = ToolButton(type: .custom)
    var preparedHoverFrames: [UIView] = []
    /// V97 (#17) / V98 (#12): 3 non-tool utility buttons to the right of Laser Pointer in Bar 2
    /// (Tabelle moved into `PreparedTool.table` so it behaves as a connected tool while keeping its Bar 2 slot).
    enum Bar2UtilityKind: CaseIterable {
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
    lazy var bar2UtilityButtons: [(Bar2UtilityKind, ToolButton)] = Bar2UtilityKind.allCases.map {
        ($0, ToolButton(type: .custom))
    }
    var bar2UtilityHoverFrames: [UIView] = []
    enum PreparedTool: String, CaseIterable {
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
    /// V105 (#26): Never restore transient popovers (.images/.stickers) or excluded tools (.table) on relaunch.
    var preparedTool: PreparedTool? = {
        guard let raw = UserDefaults.standard.string(forKey: "goodnotes.preparedTool"),
              let parsed = PreparedTool(rawValue: raw),
              parsed != .table, !parsed.isTransientPanel else { return nil }
        return parsed
    }()
    let laserChevron = UIImageView(image: UIImage(systemName: "chevron.down",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)))
    var laserPointMode = UserDefaults.standard.object(forKey: "goodnotes.laserPointMode") as? Bool ?? true
    let laserChoices = [AccessoryButton(frame: .zero), AccessoryButton(frame: .zero)]
    let laserOverlay = LaserOverlay(frame: .zero)
    weak var laserTouch: UITouch?
    var laserLineNeedsBreak = false
    var laserExpiry: Timer?
    var laserEpoch = 0
    var laserFadeLink: CADisplayLink?
    var laserFadeStart: CFTimeInterval = 0
    lazy var preparedButtons: [(PreparedTool, ToolButton)] = PreparedTool.allCases.map {
        ($0, ToolButton(type: .custom))
    }
    let hoverOverlay = PencilHoverOverlay(frame: .zero)
    let previewOverlay = ToolPreviewOverlay(frame: .zero)
    let pencilKitProjection = PencilKitProjectionView(frame: .zero)
    /// V114: Native Metal GPU Vector Engine (4× memoryless MSAA, 0 ms Lasso, 0 ms Eraser,
    /// zero pen-lift shift, shared with `ZoomViewPanel.metalZoomCanvasView`).
    let metalPageScene = MetalPageScene()
    let metalCanvasView = MetalVectorCanvasView(frame: .zero)
    let metalZoomAlternateScene = MetalPageScene()
    var metalZoomAlternatePageIndex: Int = -1
    var metalZoomAlternateRevision: UInt64 = 0
    var metalPresTrackDisplayLink: CADisplayLink?
    var metalPresTrackEndTime: CFTimeInterval = 0
    /// V119: hard cap so a pathological animation can never keep the follower alive forever.
    var metalPresTrackStartTime: CFTimeInterval = 0
    /// V133: fixed clipping host and overscan frame for the Metal canvas. The canvas is
    /// deliberately NOT inside `fingerScrollContent`; it stays a screen-space sibling and
    /// is moved with an affine transform during finger navigation. The drawable and
    /// `contentsScale` never change during a gesture.
    let metalClipView = UIView()
    var metalCanvasRestingFrame: CGRect = .zero
    var metalCompositingNavigation = false
    let metalOverscanFraction: CGFloat = 0.35
    let metalRerenderZoomRatio: CGFloat = 1.30
    /// V136: the single owner of visible-paper geometry while Core Animation
    /// moves the native scroll view. All overlay/projection consumers read
    /// this one coherent rectangle instead of polling destination values.
    let paperMotion = PaperMotionCoordinator()
    /// True while `paperMotion` drives the consumers (CA-owned motion).
    var paperMotionOwnsConsumers = false
    /// True for the duration of a programmatic page jump.
    var paperMotionPageJump = false
    /// V121: Only a timer is left — it exists purely as a safety net in case UIKit never sends a
    /// delegate callback. All the retry/wants-animation bookkeeping is gone with the settle that
    /// used to animate; settling now never produces visible motion.
    var fingerInsetSettleRetry: Timer?
    var fingerInsetSettleRetryCount = 0
    /// V137: True while a native rubber-band/zoom-bounce owns the visible
    /// paper and the presentation follower drives every consumer. This is
    /// deliberately separate from the app-driven `PaperMotionCoordinator`.
    var nativePaperMotionActive = false
    var nativePaperMotionStableFrames = 0
    var nativePaperMotionSawActivity = false
    var nativePaperMotionLastRect: CGRect = .zero
    var nativePaperMotionStartTime: CFTimeInterval = 0
    /// V138: Set while the fingers actually hold the paper beyond a legal
    /// pan/zoom limit. At release UIKit may already report the clamped
    /// destination in `contentOffset`/`zoomScale`, so the release path must
    /// remember the elastic gesture instead of re-deriving it from those
    /// destination values.
    var fingerGestureExceededLimits = false
    // V124: V116's inset settle spring latches this (guards page switching + projection).
    var settlingFingerScrollInsets = false
    /// V125: Cheap key for "which pages are in view at what resolution". Lets the scroll path
    /// skip the passive-page rebuild while nothing relevant changed — that rebuild does slot
    /// layout and bitmap work, and running it on every scroll frame is what made panning and
    /// zooming feel one beat behind the paper.
    var lastVisibleBandKey: Int = -1
    // V123: our own page-jump animation (see `startCanvasOffsetAnimation`).
    /// V120: the zoom-out floor currently WRITTEN into `minimumZoomScale`. Only changed at rest
    /// (and only ever lowered during a gesture), so a moving scroll view is never re-clamped
    /// underneath the user's fingers.
    // V123: kept only as bookkeeping for the pinch-start snapshot; nothing snaps the offset back
    // to these values any more (see `scrollViewDidEndZooming`).
    var zoomAnchorDocPoint: CGPoint?
    var zoomAnchorTouchCount: Int = 0
    var lastMultiTouchZoomOffset: CGPoint?
    var lastMultiTouchZoomScale: CGFloat?
    var sidebarAnimToken: UInt64 = 0
    var zoomOutFloorRatchet: CGFloat = 1.0
    var isMetalEngineActive: Bool { MetalInkContext.shared != nil }
    let selectionOverlay = SelectionOverlay(frame: .zero)
    let selectionBar = SelectionActionBar(frame: .zero)
    let copyNotice = UILabel()
    var copyTimer: Timer?
    var selectedIDs: Set<UUID> = []
    var selectionPath: [CGPoint] = []
    var dropTargetNoteID: UUID?
    var dragSourceNoteID: UUID?
    var lassoPoints: [CGPoint] = []
    var lassoTouch: UITouch?
    var lassoMode: LassoMode = LassoMode(rawValue:
        UserDefaults.standard.string(forKey: "goodnotes.lassoMode") ?? "") ?? .freehand
    var lassoIncludePen = UserDefaults.standard.object(forKey: "goodnotes.lassoIncludePen") as? Bool ?? true
    static let defaultLassoColor = UIColor(red: 0.10, green: 0.31, blue: 0.19, alpha: 1)
    var clipboard: [InkStroke] = [] // In-app only: handwriting, not UIPasteboard strings.
    var clipboardCenter: CGPoint = .zero
    /// V153 (P4 fix): Physical width (mm) of the page the clipboard content was
    /// copied FROM. Pasting onto a page with a different format scales all
    /// normalized coordinates by source/dest width so content keeps its exact
    /// PHYSICAL size and position (stroke thickness already lives in mm).
    var clipboardSourceWidthMM: CGFloat = 0
    var selectionResize = false
    var selectionDirectShape: UUID?
    var clippedHandleIndices: [Int] = []
    var lassoPageEpoch = 0
    var lassoDepartingButton: UIView?
    var transformTouch: UITouch?
    var transformStart: CGPoint = .zero
    var transformBounds: CGRect = .zero
    var transformBefore: [InkStroke] = []
    var transformPathSnapshot: [CGPoint] = []
    var pastePoint: CGPoint = .zero
    var pasteMenuInteraction: UIEditMenuInteraction!
    var pasteMenuVisible = false
    var selectionMenuRequested = false
    var selectionBarVisible = false
    var transformHandle: Int?
    var transformRotation = false
    var closingFragment = false
    var mergingFragment: (id: UUID, endpoint: Int)?
    var lastSelectionSnapTime: TimeInterval = 0
    var lastPencilRoll: CGFloat?
    var accumulatedRoll: CGFloat = 0
    var barrelRotationActive = false
    var barrelRotationOriginRoll: CGFloat = 0
    var barrelRotationHasMovedOffStart = false
    var lastRotationSnap: Int?
    var selectionHiddenForNavigation = false
    var lassoLiveEditedStrokeIDs: Set<UUID> = []
    var lastShapePreviewTime: TimeInterval = 0
    var previewShape: InkShape?
    var fingerDown: [UITouch: CGPoint] = [:]
    var outsidePencilDown: [UITouch: CGPoint] = [:]
    var fingerHoldTimer: Timer?
    let legacyFeedback = UISelectionFeedbackGenerator()
    // Stored properties cannot be conditionally available. Keep the cached
    // generators in types available on our iOS 17 deployment target, and
    // expose their iOS 17.5 APIs only through guarded computed properties.
    var canvasFeedbackStorage: UIFeedbackGenerator?
    var selectionFeedbackStorage: UISelectionFeedbackGenerator?

    @available(iOS 17.5, *)
    var canvasFeedback: UICanvasFeedbackGenerator {
        if let generator = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return generator }
        let generator = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = generator
        return generator
    }

    @available(iOS 17.5, *)
    var selectionFeedback: UISelectionFeedbackGenerator {
        if let generator = selectionFeedbackStorage { return generator }
        let generator = UISelectionFeedbackGenerator(view: self)
        selectionFeedbackStorage = generator
        return generator
    }

    var suppressPencilKitModelSync = false
    var pencilKitProjectionSyncQueued = false
    var pencilKitModelRevision: UInt64 = 0
    var pencilKitProjectionRevision: UInt64?
    var legacyLiveStroke: InkStroke?
    var pendingHandoffStrokes: [(stroke: InkStroke, layer: Int, revision: UInt64)] = []
    var liveInkHandoffWork: DispatchWorkItem?
    var liveInkHandoffGeneration: UInt64 = 0
    // O(1) incremental live-stroke prefix cache for long opaque freehand strokes.
    var liveFrozenStrokeID: UUID?
    var liveFrozenSampleCount = 0
    var liveFrozenContext: CGContext?
    var liveFrozenScreenRect: CGRect = .null
    var liveFrozenScale: CGFloat = 1
    var liveFrozenPencilSoftenedForce: CGFloat = 0
    // GPU-accelerated Lasso transform snapshot (120 FPS) and live direct-handle preview.
    let lassoTransformClipContainer = UIView(frame: .zero)
    let lassoTransformPreviewView = UIImageView(frame: .zero)
    var lassoTransformSnapshotActive = false
    var lastKnownHasUnderlayImages = false
    var lastKnownUnderlayImageCount = 0
    var lassoTransformAwaitingSwap = false
    var lassoTransformSwapTargetToken: UInt64 = 0
    var lassoTransformAwaitingReveal = false
    var lassoTransformRevealTargetToken: UInt64 = 0
    var lassoTransformPendingTargetTransform: CGAffineTransform = .identity
    var lassoTransformSwapFallbackWork: DispatchWorkItem?
    var lassoTransformStartRefRect: CGRect = .null
    var lassoTransformSnapshotPaperRect: CGRect = .null
    var lassoDirectLiveStrokeID: UUID?
    /// V92: Live Retina vector transform for handle-resizing Sticky Notes, Text Boxes,
    /// and note-attached items in Unified Layer 1 without mid-drag tile re-bakes.
    var lassoLiveSelectionTransform = false
    // V92 Unified Hide-Once Eraser (Precision, Standard, & Stroke): hide touched strokes once,
    // render remaining pieces on alpha-transparent overlays at 120 FPS, commit once on lift.
    var precisionEraserHiddenIDs: Set<UUID> = []
    var precisionEraserActiveLayers: Set<Int> = []
    var precisionEraserHandoffPieces: [Int: [InkStroke]] = [:]
    var precisionEraserAwaitingSwap = false
    var precisionEraserSwapFallbackWork: DispatchWorkItem?
    var selectedTileEpoch: UInt64 = 0
    /// V103 (#16) / V105 (#22): Virtualized multi-page document storage with per-page templates.
    var pages: [NotebookPage] = [NotebookPage()]
    var pageRevisions: [UInt64] = [0]
    var activePageIndex: Int = 0
    /// V103 (#16) / V106 (#5): 85% tighter vertical spacing between stacked pages (24 -> 3.6 pt).
    let pageGap: CGFloat = 3.6
    let activePageBridgeView = UIImageView()
    var activePageBridgeToken: UInt64 = 0
    /// V107 (#3): Keep bridge overlay until `pencilKitProjection` swaps freshly baked tiles!
    var activePageBridgeAwaitingSwap = false
    var activePageBridgeTargetToken: UInt64 = 0
    var activePageBridgeFallbackWork: DispatchWorkItem?
    /// V107 (#3): Dedicated backdrop shadow layer at Z-index 0 inside `fingerScrollContent`
    /// so every page casts its shadow onto the gray workspace background — NEVER onto adjacent pages!
    let pageShadowsContainer = UIView()
    var pageShadowBackdrops: [Int: PageShadowBackdropView] = [:]
    var recycledShadowBackdrops: [PageShadowBackdropView] = []
    /// V107 (#1): Smooth debounced async preview overlay for live Undo/Redo scrubbing so rapid
    /// dragging over complex strokes stays 120 FPS fluid with ZERO flicker or main-thread lag!
    let scrubPreviewOverlayView = UIImageView()
    var scrubPreviewDebounceWork: DispatchWorkItem?
    var scrubPreviewRenderToken: UInt64 = 0
    var scrubPreviewAwaitingSwap = false
    var scrubPreviewTargetToken: UInt64 = 0
    var scrubPreviewFallbackWork: DispatchWorkItem?
    /// V106 (#11): Post-scroll/zoom idle hi-res focus sync timer so fast-scrolling zoomed-out
    /// Page 1 -> Page 2 -> zooming in ALWAYS focuses Page 2 and bakes crisp Retina quality.
    var idleHighResFocusTimer: Timer?
    /// V107 (#4): Native tiled PencilKit projection state inside Zoom Area (identical priority
    /// & crispness to the normal canvas) + rightmost line ink tracker + async Retina blue box!
    var zoomBakedPageCache: [Int: (revision: UInt64, image: UIImage)] = [:]
    /// V152 (P2 #6): State key of the slice/composite currently shown in
    /// `committedImageView` — identical states are never rebuilt or clobbered.
    var zoomCommittedSliceKey: String?
    /// V152 (P2 #6): Neighbor pages with a full-page bake in flight.
    var zoomNeighborBakeInFlight = Set<Int>()
    var zoomLastStrokeDocMaxX: CGFloat?
    var zoomLineRightmostDocX: CGFloat?
    var zoomProjectionPageIndex: Int = -1
    var zoomProjectionRevision: UInt64?
    var zoomProjectionStrokeCount: Int = 0
    var zoomHandoffStrokes: [InkStroke] = []
    var zoomHandoffClearWork: DispatchWorkItem?
    var zoomUpperOverviewRefreshWork: DispatchWorkItem?
    var zoomBluePreviewRenderToken: UInt64 = 0
    /// V106 (#2): Tracks real drag movement inside Bar 2 so scrolling Bar 2 never fires haptics.
    var bar2ScrollStartOffsetX: CGFloat = 0
    var bar2ScrollMovedDuringDrag = false
    let activePaperSheet = UIView()
    var activePaperTemplateView = PageTemplateBackgroundView(frame: .zero)
    var moreTemplatesOverlay: MoreTemplatesOverlayView?
    var documentEditOverlay: DocumentEditModalOverlayView?
    var pendingPageImport: (source: AddPageImportSource, position: PageInsertPosition)?
    /// V106 (#18): Category ID when importing a custom template from "Mehr Vorlagen".
    var pendingCustomTemplateImportCategoryID: String?
    var basePageWidth: CGFloat = 0
    var documentTemplateVersion: UInt64 = 0
    var lastSyncedTemplateVersion: UInt64 = 0
    var passivePageSlots: [Int: PassivePageSlotView] = [:]
    var recycledPassiveSlots: [PassivePageSlotView] = []
    let pageRenderCache = PageRenderCache(maxEntries: 18)
    var passiveSlotRequestToken: UInt64 = 0
    var lastDocumentPageCount: Int = 1

    /// V105 (#22): Computes physical-mm-proportional canvas size for any page template
    /// relative to standard A5 Portrait (`148 x 210 mm` -> `basePageWidth`).
    /// V152 (#4): The former max/min width clamps are GONE — they compressed the
    /// 50x50 cm sheet down to ~1.48x base width (and inflated the 7x7 cm sheet), so
    /// the printed grid/ruling on big formats was physically SMALLER than on small
    /// ones. Every template now maps 1 mm to exactly `basePageWidth / 148` points,
    /// which keeps A5 byte-identical and makes all sizes physically equal across
    /// page formats (grid squares, ruling, pen width, text, tables).
    func displaySize(for template: PageTemplateDescriptor) -> CGSize {
        let baseW = basePageWidth > 1 ? basePageWidth : max(1, pageSize.width)
        guard baseW > 1 else { return .zero }
        let mm = template.physicalSizeMM
        let scale = baseW / 148.0
        let w = max(1, mm.width * scale)
        let h = max(1, mm.height * scale)
        return CGSize(width: w, height: h)
    }

    var documentLayout: DocumentPagesLayout {
        let sizes = pages.map { displaySize(for: $0.template) }
        return DocumentPagesLayout(pageSizes: sizes, pageGap: pageGap)
    }

    var page: NotebookPage {
        get { pages[activePageIndex] }
        set {
            pages[activePageIndex] = newValue
            pageRevisions[activePageIndex] &+= 1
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
    struct InkTileKey: Hashable {
        let x: Int
        let y: Int
    }
    struct InkTile {
        var layers: [CGLayer?] = [nil, nil, nil, nil]
        var scale: CGFloat = 1
        var strokeCount: Int = 0
        var renderQuality = RenderQualitySettings.default
        var lastUse: UInt64 = 0
        var estimatedBytes: Int = 0
    }
    let inkTileSize: CGFloat = 256
    let inkTileRasterLimit: CGFloat = 1024
    let inkTileViewportMargin: CGFloat = 128
    let inkTileCandidateMargin: CGFloat = 32
    let inkTileBleed: CGFloat = 4
    let inkTileInteractiveRasterScaleLimit: CGFloat = 2
    let inkTileMemoryLimit = 96 * 1024 * 1024
    var inkTiles: [InkTileKey: InkTile] = [:]
    var inkTileCacheBytes = 0
    var inkTileAccessClock: UInt64 = 0
    var inkCacheViewportRect: CGRect = .null
    var inkCacheBasePageWidth: CGFloat = 0
    var inkTileBakeLink: CADisplayLink?
    var inkLayerCount = -1
    var strokeIndex: [UUID: Int] = [:]
    var strokeIndicesByID: [UUID: [Int]] = [:]
    var strokeIndicesByNoteParent: [UUID: [Int]] = [:]
    var noteIndices: [Int] = []
    var tableIndices: [Int] = []
    var layerBuckets: [[Int]] = [[], [], [], []]
    // Live gesture edits are isolated from the retained page raster. Selection
    // transforms keep only selected slots live; erasing stages local fragments
    // by stable original slot until touch-up.
    var transformPreviewIndices: [Int] = []
    var transformPreviewIndicesByLayer: [[Int]] = [[], [], [], []]
    var transformPreviewIDs: Set<UUID> = []
    var transformPrimarySource: InkStroke?
    /// V111: Gesture-invariant selection metadata cached once at drag start so 120 Hz
    /// `updateSelectionTransform` avoids allocating/sorting `selectedStrokes` 8x per frame.
    var transformSelectionHasNote = false
    var transformSelectionAllNotes = false
    var transformSelectionAllTexts = false
    var transformSelectionAllCanAttach = false
    var transformSelectionAttachSourceOwner: UUID?
    /// V111: True GPU-only drag state — during `lassoTransformSnapshotActive` (when not
    /// clipping into a Sticky Note), skip per-frame model sample mutations and apply once on lift.
    var lassoTransformDeferredApplier: ((InkStroke) -> InkStroke)?
    var lassoTransformDeferredTranslation: CGPoint?
    var lassoTransformModelSynced = true
    var lassoTransformHasMovedOrChanged = false
    var transformBackdropRect: CGRect = .null
    var transformBackdropLayers: [CGLayer?] = [nil, nil, nil, nil]
    var transformBackdropReady = false
    var transformDirtyRect: CGRect = .null
    var strokeBoundsCache: [UUID: CGRect] = [:]
    /// V113: Maps each stroke ID to its inserted `spatialGrid` cell keys so O(K) in-place
    /// Lasso drops update ONLY the K moved strokes' cells instead of rebuilding all N strokes!
    var strokeGridCellsByID: [UUID: [Int]] = [:]
    struct SpatialBoundsCacheEntry {
        let sampleCount: Int
        let firstX: Double
        let firstY: Double
        let midX: Double
        let midY: Double
        let lastX: Double
        let lastY: Double
        let widthMM: Double
        let aspectMilli: Int
        let normalizedBounds: CGRect
        let gridBounds: CGRect
    }
    /// V113: Fast fingerprint-guarded spatial bounds cache so even structural `rebuildStrokeIndex()`
    /// calls skip scanning 200,000+ unchanged `StrokeSample`s (20-30x faster on dense pages!).
    var strokeSpatialFingerprintCache: [UUID: SpatialBoundsCacheEntry] = [:]
    /// V113: Cached normalized bounds per active eraser working stroke index so 120 Hz
    /// `drawLiveInk` clip-culls off-rect fragments in O(1)!
    var eraserWorkingNormBounds: [Int: CGRect] = [:]
    // Grid coordinates are page-normalized, projected onto a canonical 720pt
    // reference page. This keeps its 96-unit cells stable across zoom/rotation;
    // canvas queries are converted back to these same reference coordinates.
    let spatialReferenceWidth: CGFloat = 720
    var spatialCell: CGFloat = 96
    var spatialGrid: [Int: [UUID]] = [:]

    /// V111: Bounded per-page spatial-index LRU cache (8 pages, keyed by `NotebookPage.id`)
    /// so switching active focus to a content-heavy page restores hit-test & bounds tables in O(1).
    struct CachedPageSpatialIndex {
        let revision: UInt64
        let aspectKey: Int
        let strokeCount: Int
        let strokeIndex: [UUID: Int]
        let strokeIndicesByID: [UUID: [Int]]
        let strokeIndicesByNoteParent: [UUID: [Int]]
        let noteIndices: [Int]
        let tableIndices: [Int]
        let layerBuckets: [[Int]]
        let strokeBoundsCache: [UUID: CGRect]
        let spatialGrid: [Int: [UUID]]
        let strokeGridCellsByID: [UUID: [Int]]
        var lastUse: UInt64
    }
    var pageSpatialIndexCache: [UUID: CachedPageSpatialIndex] = [:]
    var pageSpatialIndexClock: UInt64 = 0
    var adjacentPagePrewarmWork: DispatchWorkItem?
    // inkLayerCount is the immutable prefix represented by every retained
    // tile. A live stroke stays above the four cached layers until touch-up.
    // Raw samples of the current gesture only. Both smoothing passes are
    // computed from these, so repeated Pencil updates never compound blur.
    var liveRawSamples: [StrokeSample] = []
    /// V120: how many samples of the current stroke already received their ONE stabilisation
    /// pass. Without this the whole tail was re-smoothed on every Pencil sample, so the stroke
    /// visibly re-settled when the pencil lifted.
    var stabilizedSampleCount: Int = 0
    /// V126: highest sample index that has already received its FINAL stabilised value.
    /// Anything at or below this is never rewritten again — that is what keeps the drawn line
    /// from moving while the pencil keeps going.
    var liveStrokeMaxNormalizedExtent: CGFloat = 0
    var liveStrokeFarthestDelta = CGPoint.zero
    // Ephemeral predictions are rendered over live ink but never enter page/history/cache.
    var predictedGhostSamples: [StrokeSample] = []
    var predictedGhostInk: InkStroke?
    var predictedGhostRect: CGRect = .null
    // Reused by the live two-pass smoother; capacity stabilizes after its first tail.
    var stabilizeScratch: [StrokeSample] = []
    var pendingInkRect: CGRect = .null

    /// Coalesce canvas invalidations while asking UIKit to redraw only their union.
    func invalidateInk(_ rect: CGRect) {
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
    func canvasPoint(_ x: Double, _ y: Double, frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + CGFloat(x) * frame.width,
                y: frame.minY + CGFloat(y) * frame.height)
    }

    func inkWidth(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        // Keep live and hover widths faithful: 0.1 mm and 0.2 mm must not be
        // flattened to the same preview diameter by an old 0.7 pt floor.
        // V151 (#4): mm resolve against the active page's physical width.
        max(0.05, CGFloat(max(0.1, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) * frame.width)
    }

    func inkPadding(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        let multiplier: CGFloat
        if stroke.tool == .pencil { multiplier = 2.6 }
        else if stroke.tool == .fineliner && stroke.appearance.kind == "brush" { multiplier = 8 }
        else if stroke.tool == .fineliner && stroke.appearance.kind == "fountain" { multiplier = 3.5 }
        else { multiplier = 1.6 }
        return inkWidth(for: stroke, frame: frame) * multiplier + 8
    }

    /// Conservative stroke bounds for cache commits and non-live mutations.
    func dirtyRect(for stroke: InkStroke, frame: CGRect) -> CGRect {
        if stroke.isTable, let td = stroke.tableData {
            let b = td.bounds
            let rect = CGRect(x: frame.minX + b.minX * frame.width,
                              y: frame.minY + b.minY * frame.height,
                              width: b.width * frame.width,
                              height: b.height * frame.height)
            let pad = max(4, frame.width * CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) + 4)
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

    func clearPredictedGhost() -> CGRect {
        let previous = predictedGhostRect
        predictedGhostSamples.removeAll(keepingCapacity: true)
        predictedGhostInk = nil
        predictedGhostRect = .null
        return previous
    }

    func predictedInkBounds(for stroke: InkStroke, frame: CGRect) -> CGRect {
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

    func updatePredictedGhost() {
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

    func drawPredictedGhost(in ctx: CGContext, frame: CGRect) {
        guard activePencil != nil, let ghost = predictedGhostInk else { return }
        renderInk(ghost, in: ctx, frame: frame, preview: false, opacity: 0.55,
                  stage: .predictedGhost)
    }

    /// Invalidate the bounded tail that smoothing or the current nib can alter.
    func invalidateInkTail() {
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

    func invalidateInkLayers() {
        cancelInkTileBake()
        inkLayerCount = -1
        inkTiles.removeAll(keepingCapacity: true)
        inkTileCacheBytes = 0
        inkCacheViewportRect = .null
    }
    struct HistoryEntry {
        var pageIndex: Int
        let pageID: UUID?
        let before: [InkStroke]
        let after: [InkStroke]
        let beforeTemplate: PageTemplateDescriptor?
        let afterTemplate: PageTemplateDescriptor?
        /// V109 (#12) / V175: Page deletion(s) or insertion(s) enabling full Undo/Redo across page mutations.
        let deletedPages: [(index: Int, page: NotebookPage, revision: UInt64)]
        let insertedPages: [NotebookPage]
        let insertedAtIndex: Int?
        let previousActivePageIndex: Int?

        var isPageCountMutation: Bool {
            !deletedPages.isEmpty || !insertedPages.isEmpty
        }

        init(pageIndex: Int,
             pageID: UUID? = nil,
             before: [InkStroke],
             after: [InkStroke],
             beforeTemplate: PageTemplateDescriptor? = nil,
             afterTemplate: PageTemplateDescriptor? = nil,
             deletedPage: NotebookPage? = nil,
             deletedRevision: UInt64 = 0,
             deletedPages: [(index: Int, page: NotebookPage, revision: UInt64)] = [],
             insertedPages: [NotebookPage] = [],
             insertedAtIndex: Int? = nil,
             previousActivePageIndex: Int? = nil) {
            self.pageIndex = pageIndex
            self.pageID = pageID
            self.before = before
            self.after = after
            self.beforeTemplate = beforeTemplate
            self.afterTemplate = afterTemplate
            if let deletedPage {
                self.deletedPages = [(index: pageIndex, page: deletedPage, revision: deletedRevision)]
            } else {
                self.deletedPages = deletedPages
            }
            self.insertedPages = insertedPages
            self.insertedAtIndex = insertedAtIndex
            self.previousActivePageIndex = previousActivePageIndex
        }
    }
    var undoStack: [HistoryEntry] = []
    var redoStack: [HistoryEntry] = []
    var pendingHistoryBefore: [InkStroke]?
    enum PreferenceKey {
        static let tool = "goodnotes.selectedTool"
        static let lastDrawingTool = "goodnotes.lastDrawingTool"
        static let eraserMode = "goodnotes.eraserMode"
        static let eraserSize = "goodnotes.eraserSize"
        static let dock = "goodnotes.dockEdge"
        static let protectPen = "goodnotes.protectFineliner" // V10 migration only
        static let includePen = "goodnotes.includeFineliner"
        static let autoDeselect = "goodnotes.autoDeselectEraser"
    }
    var tool: DrawingTool = DrawingTool(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.tool) ?? "") ?? .fineliner
    var eraserMode: EraserMode = EraserMode(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.eraserMode) ?? "") ?? .standard
    var eraserSizeIndex: Int = {
        let saved = UserDefaults.standard.object(forKey: PreferenceKey.eraserSize) as? Int ?? 1
        return (0...2).contains(saved) ? saved : 1
    }()
    var lassoIncludeNotes = UserDefaults.standard.object(
        forKey: "goodnotes.lassoFilter.Notizzettel") as? Bool ?? true
    var lassoIncludeImages = UserDefaults.standard.object(
        forKey: "goodnotes.lassoFilter.Bilder") as? Bool ?? true
    var lassoIncludeText = UserDefaults.standard.object(
        forKey: "goodnotes.lassoFilter.Text") as? Bool ?? true
    var externalDropActive = false
    var externalDropLockedOffset: CGPoint?
    var eraserNoteID: UUID?
    var extraLassoFilters = ["Textmarker", "Buntstift", "Tape"].map {
        UserDefaults.standard.object(forKey: "goodnotes.lassoFilter.\($0)") as? Bool ?? true
    }
    var extraEraserFilters = ["Textmarker", "Buntstift", "Tape"].map {
        UserDefaults.standard.object(forKey: "goodnotes.eraserFilter.\($0)") as? Bool ?? true
    }
    var includeFineliner: Bool = {
        if let saved = UserDefaults.standard.object(forKey: PreferenceKey.includePen) as? Bool {
            return saved
        }
        // Preserve an existing V10 protection preference when inverting semantics.
        return !UserDefaults.standard.bool(forKey: PreferenceKey.protectPen)
    }()
    var autoDeselectEraser = UserDefaults.standard.bool(forKey: PreferenceKey.autoDeselect)
    var floatingHidden = false // Transient: intentionally NEVER persisted.
    var animatingFloatingVisibility = false
    var floatingVisibilityEpoch = 0
    // Zoom-independent screen diameters: 1.25× of the 28/50/80 pt Bar-3 rings
    // (35 / 62.5 / 100 pt) so all three sizes are visibly distinct at any zoom.
    let eraserScreenDiameters: [CGFloat] = [35, 62.5, 100]
    enum PreviousToolBeforeEraser: Equatable {
        case drawing(DrawingTool)
        case prepared(PreparedTool)
    }
    var previousToolBeforeEraser: PreviousToolBeforeEraser?
    // Keep the last drawing tool separately so later tools can join the toolbar.
    var lastNonEraserTool: DrawingTool = {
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
    var queuedTool: (tool: DrawingTool, pencil: Bool)?
    var consumedWindowTouches: Set<UITouch> = []
    var suppressHoverUntilLift = false
    var windowDismissalLiftObserved = false
    var dismissedHoverPoint: CGPoint = .zero
    var pageSize: CGSize = .zero {
        didSet { if !syncingFingerScrollView && canvasGeometryLayoutDepth == 0 { updatePencilKitSurfaceGeometry() } }
    }
    // Avoid publishing partially updated viewport/page geometry from property
    // observers in the middle of layout (especially the first empty page).
    var canvasGeometryLayoutDepth = 0
    var canvasRect: CGRect = .zero {
        didSet { if !syncingFingerScrollView && canvasGeometryLayoutDepth == 0 { updatePencilKitSurfaceGeometry() } }
    }
    var zoom: CGFloat = 1 {
        didSet { if !syncingFingerScrollView && canvasGeometryLayoutDepth == 0 { updatePencilKitSurfaceGeometry() } }
    }
    var gestureZoom: CGFloat = 1
    var pinchStartZoom: CGFloat = 1
    var pinchStartScale: CGFloat = 1
    var pinchStartDistance: CGFloat = 0

    // At maximum zoom only 30 % of the sheet width remains visible. Derive it
    // from the real viewport instead of assuming the page fills the canvas.
    var effectiveMaximumZoom: CGFloat {
        guard pageSize.width > 0, canvasRect.width > 0 else { return 1 / 0.30 }
        return max(1 / 0.30, canvasRect.width / (pageSize.width * 0.30))
    }

    func visibleFitMinimumZoom(forZoom z: CGFloat? = nil, offsetY: CGFloat? = nil) -> CGFloat {
        let layout = documentLayout
        guard layout.pageCount > 0, canvasRect.width > 40, canvasRect.height > 40 else { return 1.0 }
        let activeZ = max(0.15, z ?? fingerScrollView.zoomScale)
        let offY = offsetY ?? fingerScrollView.contentOffset.y
        let visMinY = offY / activeZ
        let visMaxY = (offY + canvasRect.height) / activeZ
        var maxW: CGFloat = 0
        var maxH: CGFloat = 0
        var found = false
        for i in 0..<layout.pageCount {
            let r = layout.localRect(forPage: i)
            if r.maxY >= visMinY && r.minY <= visMaxY {
                maxW = max(maxW, r.width)
                maxH = max(maxH, r.height)
                found = true
            }
        }
        if !found {
            let r = layout.localRect(forPage: max(0, min(layout.pageCount - 1, activePageIndex)))
            maxW = r.width
            maxH = r.height
        }
        guard maxW > 1, maxH > 1 else { return 1.0 }
        let fitW = (canvasRect.width - 24) / maxW
        let fitH = (canvasRect.height - 24) / maxH
        return max(0.18, min(1.0, min(fitW, fitH)))
    }

    /// Dynamic zoom-out floor: scales down so large formats (up to 50×50 cm) fit centered
    /// in the viewport, while never auto-zooming in when scrolling onto smaller pages;
    /// ratchets back up to 1.0 only as the user manually zooms back in.
    var effectiveMinimumZoom: CGFloat {
        min(visibleFitMinimumZoom(), zoomOutFloorRatchet)
    }

    func updateZoomOutFloorRatchet(forSettledOrRisingZoom z: CGFloat) {
        let visMin = visibleFitMinimumZoom(forZoom: z)
        if visMin < zoomOutFloorRatchet {
            zoomOutFloorRatchet = max(visMin, min(1.0, z))
        } else if z > zoomOutFloorRatchet {
            zoomOutFloorRatchet = min(1.0, z)
        }
    }
    var pan: CGPoint = .zero {
        didSet { if !syncingFingerScrollView && canvasGeometryLayoutDepth == 0 { updatePencilKitSurfaceGeometry() } }
    }
    // Unrestricted finger translation is kept separately from the rubber-banded display.
    // Never feed the softened position back into the active gesture.
    var gesturePan: CGPoint = .zero
    var panVelocity: CGPoint = .zero
    var panSampleTime: TimeInterval = 0
    var fingers: [UITouch: CGPoint] = [:]
    var gestureHadMultipleFingers = false
    var pencilIntentUntil: TimeInterval = 0
    var pencilPosition: CGPoint = .zero
    var hoverGrainSequence = 0
    var lastPinchCenter: CGPoint?
    var lastPinchDistance: CGFloat?
    var canvasPinch: UIPinchGestureRecognizer?
    let fingerScrollView = FingerCanvasScrollView()
    // User-owned finger navigation. UIScrollView remains a clipping/layout
    // host; it is never allowed to drive the user's pan, zoom or rebound.
    var ownedPan: UIPanGestureRecognizer?
    var ownedPinch: UIPinchGestureRecognizer?
    var ownedMotionLink: CADisplayLink?
    var ownedMotionLastTime: CFTimeInterval = 0
    var ownedNavigationActive = false
    var ownedElasticPencilReturn = false
    var ownedPanTouchCount = 0
    var ownedGlideLink: CADisplayLink?
    var ownedGlideStartOffset = CGPoint.zero
    var ownedGlideTargetOffset = CGPoint.zero
    var ownedGlideStartZoom: CGFloat = 1
    var ownedGlideTargetZoom: CGFloat = 1
    var ownedGlideStartTime: CFTimeInterval = 0
    var ownedGlideDuration: TimeInterval = 0.26
    var zoomBoxPendingVisibilityAnimated = true
    var zoomNavigationPencilLocked = false
    var zoomAreaPencilReturn = false
    var zoomOverviewGestureActive = false
    var zoomPanelGestureActive = false
    var ownedApplyingFrame = false
    var ownedRawOffset = CGPoint.zero
    var ownedVelocity = CGPoint.zero
    var ownedZoomVelocity: CGFloat = 0
    var ownedTargetZoom: CGFloat = 1
    var ownedPinchStartZoom: CGFloat = 1
    var ownedPinchTouchCount = 0
    var ownedPinchAnchorDocument = CGPoint.zero
    var ownedHasPinchAnchor = false
    let fingerScrollContent = UIView()
    var lastFingerCanvasRect: CGRect = .zero
    var lastFingerContentSize: CGSize = .zero
    var syncingFingerScrollView = false
    var fingerScrollDidMove = false
    var needsFingerInsetSettle = false
    /// V109 (#5): Exact document-space pinch anchor + last valid 2-finger `(contentOffset, zoomScale)`
    /// sampled while 2+ fingers are actively pinching `fingerScrollView` — mathematically locks the
    /// zoom focal point directly under the user's fingers so zooming in NEVER pushes the page upward!
    var recognizerPinching = false
    var recognizerPinchCenter: CGPoint = .zero
    var activePencil: UITouch? {
        didSet { updateFingerScrollViewTouchPolicy() }
    }
    var strokeStart: TimeInterval = 0
    var lastEraserPoint: CGPoint?
    var eraserDirtyRegion: CGRect = .null
    // inkLayerCount describes the retained pixels before the live erase began.
    var eraserCachedStrokeCount = -1
    // Eraser edits are staged by original slot during contact; the page and its
    // spatial index remain stable until lift, avoiding a full rebuild per sample.
    var eraserWorkingStrokes: [Int: [InkStroke]] = [:]
    var spring: CADisplayLink?
    var springLastTimestamp: CFTimeInterval = 0
    var springPanTarget: CGPoint = .zero
    var springFreezePanTarget = false
    var springAnchorScreen: CGPoint?
    var springAnchorPage: CGPoint?
    var hoverActive = false
    var hasSeenPencilHover = false
    var observedPencilRoll = false
    var currentNibRoll: CGFloat = 0
    let fountainHoverForce: CGFloat = 0
    let brushHoverForce: CGFloat = 0
    var previewTargetVisible = false
    var shadowTargetVisible = false
    var hoverExpiry: Timer?
    var shadowContact = false
    var pencilOnAccessory = false
    var holdTimer: Timer?
    var holdPoint: CGPoint = .zero
    var heldShape: InkShape?
    var strokeStartSnap: CGPoint?
    var lastSnapAnchor: CGPoint?
    var lastFeedbackSnapAnchor: CGPoint?
    var angleSnapDirection: Int?
    let shapeFeedback = UIImpactFeedbackGenerator(style: .medium)
    var floatingDock: DockEdge = DockEdge(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.dock) ?? "") ?? .top
    var lastPreviewDock: DockEdge = .top
    var canvasLayoutSize: CGSize = .zero
    var canvasLayoutStatusInset: CGFloat = -1
    var canvasLayoutBottomInset: CGFloat = -1
    var draggingFloating = false
    var dockTouchOrigin: CGPoint = .zero
    var dockHoldOrigin: CGPoint = .zero
    var dockHoldCenter: CGPoint = .zero
    var dockGripOffset: CGPoint = .zero
    var dockPreviewSquare = false
    var dockPreviewEdge: DockEdge = .top
    var dockFingerPoint: CGPoint = .zero
    var dockFollowLink: CADisplayLink?
    var dockFollowTime: CFTimeInterval = 0
    var dockPreviewHoldPoint: CGPoint = .zero
    var dockPreviewWaitingForMotion = false
    var dockSettleAnimation = false
    var outgoingBar: UIView?
    let eraserSizesClip = UIView()
    let floatingIcon = UIImageView()
    let penSettings = PenSettingsStore()
    let penDock = PenDockView()
    let noteDock = NoteColorDock()
    let formsDock = FormsDockView()
    var squeezeMoveHintView: UIView?
    var squeezeMoveHintDismiss: DispatchWorkItem?
    var isSqueezeMoveDragging = false
    enum TextSelectionMode {
        case none
        /// "Text bearbeiten": solid border ONLY, live UITextView + Bar 3, no handles/rotation.
        case textEdit
        /// "Textfeld bearbeiten": solid border + ONLY left/right width handles [6, 7] + top rotation handle.
        case textBoxEdit
    }
    let textDock = TextDockView()
    var activeTextFormatting: TextFormatting = TextToolPreferences.shared.formatting
    var activeTextPopoverControl: TextDockView.Control?
    var activeSelectionTextAction: SelectionAction?
    var textSelectionMode: TextSelectionMode = .none
    /// V88 (#15) + V92: Ephemeral in-memory pin flag — resets to `false` on every app restart
    /// and automatically expires whenever the user leaves the text creation workflow.
    var isTextToolPinned = false
    /// Tracks whether the current `.textEdit` -> `.textBoxEdit` workflow originated from the
    /// Text tool so clearing the selection returns to `.text` when `isTextToolPinned` is active.
    var returnToTextToolWhenCleared = false
    var toolBeforeTextTool: DrawingTool = .fineliner
    var preparedBeforeTextTool: PreparedTool?
    var editingTextStrokeID: UUID?
    var editingTextBeforeStrokes: [InkStroke]?
    var editingTextWasNewlyCreated = false
    var textEditorIsAutoGrowing = false
    var textEditorAnchorPointNorm: CGPoint = .zero
    var activeTypingFormatting: TextFormatting = TextToolPreferences.shared.formatting
    var textEditorLastAppliedScale: CGFloat = 0
    var activeKeyboardHeight: CGFloat = 0
    var transformLastScreenPoint: CGPoint = .zero
    var transformStartScreenPoint: CGPoint = .zero
    var transformHadSignificantMotion = false
    /// V108 (#6): Guards an in-flight spring page-jump scroll animation (e.g. Add Page or Sidebar tap)
    /// against cancellation by concurrent popover dismissal or `syncFingerScrollViewGeometry()`.
    var isAnimatingPageJump = false
    /// V175: Locks active-page focus switching and canvas/sidebar input during a programmatic
    /// sidebar/insert page-jump glide until the destination settles.
    var isPageJumpGlideLocked = false
    var isZoomVisibilityGlide = false
    var liveStrokeSpeedPtPerSec: CGFloat = 0
    var lastPencilSpeedPoint: CGPoint?
    var lastPencilSpeedTime: TimeInterval = 0
    let textEditorContainer = TextEditorHostView()
    let textEditorView = NotebookTextView()
    let textEditorMovePill = UIView()
    let textEditorWidthHandle = UIView()
    var textEditorMoveStartNormalized: CGPoint = .zero
    var textEditorMoveStartRect: CGRect = .zero
    var textEditorWidthStartRatio: CGFloat = 0.36
    var textEditorWidthStartScreenX: CGFloat = 0
    var activePenFamily: PenFamily {
        PenFamily.allCases.first(where: { $0.drawingTool == tool }) ?? .main
    }

    enum DockEdge: String { case top, left, right, bottom }
    var barHeight: CGFloat { 50 } // Room for square Bar-3 controls.
    var barCornerRadius: CGFloat { 23 } // Outward Bar-2 arcs reach this far below its body.
    // V97 (#13): Slightly more compact Bar 1 (~130 px @2x = 65 pt total) so Bar 2 and canvas shift up cleanly.
    var upperGreenBaseHeight: CGFloat { 33.0 }
    var secondBarHeight: CGFloat { 46 } // Larger toolbar and tool targets.
    func resolvedStatusInset() -> CGFloat {
        max(32, max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0) + 4)
    }
    /// V97 (#13): Detects iPad windowed / Stage Manager / iPadOS 26 traffic-light controls
    /// occupying top-left so the Home button shifts cleanly to their right.
    func hasTopLeftWindowControls() -> Bool {
        if let win = window {
            let screenBounds = win.screen.bounds
            if win.bounds.width < screenBounds.width - 2 ||
               win.bounds.height < screenBounds.height - 2 {
                return true
            }
        }
        let topSafe = max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0)
        return topSafe >= 44
    }
    // Compact eraser dock: contiguous size rings instead of three huge cells.
    var dockSize: CGSize { dockSize(for: floatingDock) }
    func dockSize(for edge: DockEdge) -> CGSize {
        let side: Bool = edge == .left || edge == .right
        let horizWidth = workspaceWidth
        if let preparedTool, preparedTool.hasEmptyDock {
            if preparedTool == .text {
                if side {
                    return CGSize(width: TextDockView.verticalPreferredHeight, height: barHeight)
                }
                // V104 (#4): In Sticky Bar 3, keep full unclamped horizontal width inside
                // compactStickyScroll so Font Family, Font Size, Color, and square icons never shrink!
                if compactStickyActive {
                    return CGSize(width: TextDockView.horizontalPreferredWidth, height: barHeight)
                }
                let limit: CGFloat = max(240, horizWidth - 20)
                return CGSize(width: min(limit, TextDockView.horizontalPreferredWidth), height: barHeight)
            }
            if preparedTool == .forms {
                if side {
                    return CGSize(width: FormsDockView.preferredWidth, height: barHeight)
                }
                let limit: CGFloat = max(240, horizWidth - 20)
                return CGSize(width: min(limit, FormsDockView.preferredWidth), height: barHeight)
            }
            let pref: CGFloat = preparedTool == .note ? 430 : 320
            return CGSize(width: side ? pref : min(max(220, horizWidth - 20), pref),
                          height: barHeight)
        }
        if tool == .eraser {
            let limit: CGFloat = side ? 270 : 366
            let width: CGFloat = side ? limit : min(max(220, horizWidth - 20), limit)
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
        // V104 (#4): In Sticky Bar 3, NEVER clamp Pen Bar 3 width — let compactStickyScroll
        // scroll smoothly so thickness buttons are never clipped and all colors stay accessible!
        let width: CGFloat = (side || compactStickyActive)
            ? preferred
            : min(max(240, bounds.width - 20), preferred)
        return CGSize(width: width, height: barHeight)
    }
    var eraserRadius: CGFloat {
        eraserScreenDiameters[eraserSizeIndex] * 0.5 * eraserMode.radiusFactor
    }
    var eraserRadiusInPage: CGFloat {
        if isZoomViewActive && isZoomAreaDrawing {
            return eraserRadius / max(1, zoomAreaEffectivePageWidth)
        }
        return eraserRadius / max(1, pageFrame.width)
    }


    // Moved stored properties from extensions for modular file splitting
    /// the limits are piecewise CONSTANT — no per-frame oscillation, no moving
    /// target, nothing to resist. The cache key carries a layout fingerprint so
    /// page/template/gap changes invalidate it immediately.
    var stableHorizontalSpanCache:
        (fingerprint: Int, centerPage: Int, span: (minX: CGFloat, maxX: CGFloat))?
    var paperModelAnchorPending = true
    var paperModelAnchorRetryScheduled = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupFloatingAndDocks()
        setupPopoversAndBar2Chrome()
        setupTimerRulerAndZoomView()
        setupFingerScrollAndPaperHost()
        setupSelectionBarGesturesAndSession()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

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
        if window != nil {
            // V151 (#5): attach-time prime so the FIRST gesture after launch,
            // app switch, or a Stage Manager reconfiguration never reads stale
            // scroll/PencilKit/Metal geometry.
            primeCanvasGeometryOnWindowAttach()
        }
    }

    /// V151 (#5): Completes any pending layout on the next main-loop turn and
    /// publishes one consistent geometry state — scroll-view frame/insets, the
    /// PencilKit surface, and the Metal drawable at the true paper frame —
    /// before a gesture can consume it. Skipped while owned navigation is
    /// active so an in-flight gesture is never disturbed; every callee keeps
    /// its own mid-gesture guards, and zero-size bounds degrade to a safe
    /// no-op until the first real layout pass.
    func primeCanvasGeometryOnWindowAttach() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, !self.ownedNavigationActive else { return }
            self.layoutIfNeeded()
            self.fingerScrollView.layoutIfNeeded()
            self.syncFingerScrollViewGeometry()
            self.updatePencilKitSurfaceGeometry()
            if self.isMetalEngineActive {
                self.renderMetalPageRectInSelf(self.livePageScreenFrame(), syncWithTransaction: true)
            }
            self.anchorPaperModelAtIdleIfNeeded()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let bar2ToolbarObserver { NotificationCenter.default.removeObserver(bar2ToolbarObserver) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        metalPresTrackDisplayLink?.invalidate()
        ownedMotionLink?.invalidate()
        ownedGlideLink?.invalidate()
        inkTileBakeLink?.invalidate()
        diagnosticDisplayLink?.invalidate()
        spring?.invalidate()
        hoverExpiry?.invalidate()
        holdTimer?.invalidate()
        fingerHoldTimer?.invalidate()
        copyTimer?.invalidate()
        laserExpiry?.invalidate()
    }


    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // V99 (#7): Never begin any canvas gesture (pan/pinch/dock/tap) while a large modal is open.
        if hasActiveModalWindow { return false }
        if gestureRecognizer === ownedPan || gestureRecognizer === ownedPinch {
            guard zoomAreaGestureRect == nil && !fingerScrollView.shouldBlockFingerNavigation &&
                !externalDropActive else { return false }
            let pt = gestureRecognizer.location(in: self)
            let onPopup =
                (penPanel != nil && penBubble.frame.contains(pt)) ||
                (openPopover != nil && popover.frame.contains(pt)) ||
                (preparedPanelKind != nil && preparedPanel.frame.contains(pt)) ||
                (arrowheadBarPopover != nil && !arrowheadSheetBubble.isHidden && arrowheadSheetBubble.frame.contains(pt)) ||
                (isSidebarOpen && sidebarPresentedAsSheet && sidebarSheetBubble.frame.contains(pt)) ||
                (activeSelectionSubmenuView.map { $0.superview != nil && !$0.isHidden && $0.frame.contains(pt) } ?? false)
            return !onPopup
        }
        if let canvasPinch, gestureRecognizer === canvasPinch {
            return activePencil == nil && scrubOriginal == nil
        }
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvasGeometryLayoutDepth += 1
        defer { canvasGeometryLayoutDepth -= 1 }
        paperMotion.setHostFrame(bounds)
        let statusInset = layoutTopBarChromeAndTabs()
        layoutBar2Chrome()
        layoutHistoryFloatingAndPopovers()
        layoutSidebarAndCanvasSync(statusInset: statusInset)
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


    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesCancelled(touches, with: event)
    }
}
