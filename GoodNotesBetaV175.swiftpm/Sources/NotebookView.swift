import UIKit
import GoodNotesEngine

// MARK: - NotebookView.swift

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

// MARK: - NotebookView+Setup.swift

extension NotebookView {
    func setupFloatingAndDocks() {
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
        // V103 (#10): Internal scroll view lets side-docked Bar 3 scroll vertically when window
        // height is too tight, while leaving horizontal/standard docks flush and unclipped.
        floatingBarScroll.backgroundColor = .clear
        floatingBarScroll.showsHorizontalScrollIndicator = false
        floatingBarScroll.showsVerticalScrollIndicator = false
        floatingBarScroll.alwaysBounceHorizontal = false
        floatingBarScroll.alwaysBounceVertical = false
        floatingBarScroll.delaysContentTouches = false
        floatingBarScroll.canCancelContentTouches = true
        floatingBarScroll.clipsToBounds = true
        floatingBarScroll.isScrollEnabled = false
        floatingBarScroll.layer.cornerRadius = 12
        floatingBar.addSubview(floatingBarScroll)
        // Clip only the three rings; the dock shadow must remain outside.
        eraserSizesClip.clipsToBounds = true
        floatingBarScroll.addSubview(eraserSizesClip)
        modeButton.addTarget(self, action: #selector(openModes), for: .touchUpInside)
        modeButton.display(eraserMode)
        floatingBarScroll.addSubview(modeButton)
        let controlImage = UIImage(named: "EraserControls", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        controlsButton.setImage(controlImage, for: .normal)
        controlsButton.imageView?.contentMode = .scaleAspectFit
        controlsButton.accessibilityLabel = "Erweiterte Einstellungen"
        controlsButton.addTarget(self, action: #selector(openControls), for: .touchUpInside)
        floatingBarScroll.addSubview(controlsButton)
        for sizeButton in sizeButtons {
            sizeButton.isSelectedSize = sizeButton.index == eraserSizeIndex
            sizeButton.addTarget(self, action: #selector(selectEraserSize(_:)), for: .touchUpInside)
            eraserSizesClip.addSubview(sizeButton)
        }
        floatingIcon.contentMode = .scaleAspectFit
        floatingIcon.isUserInteractionEnabled = false
        floatingIcon.isHidden = true
        floatingBar.addSubview(floatingIcon)
        floatingBarScroll.addSubview(penDock)
        floatingBarScroll.addSubview(noteDock)
        floatingBarScroll.addSubview(textDock)
        floatingBarScroll.addSubview(formsDock)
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
            self.syncSqueezeRingState()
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
        // V104 (#6): Strict mutual exclusion between Bar 3 scrolling & perpendicular undock!
        // Dragging vertically inside a low-height side-docked Bar 3 strictly scrolls ONLY;
        // dragging horizontally off the side-docked bar strictly undocks ONLY (even from colors!).
        dockHold.scrollAxisForStart = { [weak self] windowPoint in
            guard let self else { return .none }
            self.floatingBarScrollStartOffset = self.floatingBarScroll.contentOffset
            self.penColorsScrollStartOffset = self.penDock.colorsScroll.contentOffset
            let isSide = (self.floatingDock == .left || self.floatingDock == .right)
            if isSide && self.floatingBarScroll.isScrollEnabled {
                return .vertical
            }
            if !self.penDock.isHidden &&
               self.penDock.colorsScroll.contentSize.width > self.penDock.colorsScroll.bounds.width + 1 {
                let ptInColors = self.penDock.colorsScroll.convert(windowPoint, from: nil)
                if self.penDock.colorsScroll.bounds.contains(ptInColors) {
                    return isSide ? .vertical : .horizontal
                }
            }
            return .none
        }
        dockHold.shouldAbortDrag = { [weak self] in
            guard let self else { return true }
            return self.penDock.isReorderingColors
        }
        dockHold.onDidBeginDrag = { [weak self] in
            guard let self else { return }
            if self.floatingBarScroll.panGestureRecognizer.state == .began ||
               self.floatingBarScroll.panGestureRecognizer.state == .changed {
                self.floatingBarScroll.panGestureRecognizer.isEnabled = false
                self.floatingBarScroll.panGestureRecognizer.isEnabled = true
                self.floatingBarScroll.setContentOffset(self.floatingBarScrollStartOffset, animated: false)
            }
            if self.penDock.colorsScroll.panGestureRecognizer.state == .began ||
               self.penDock.colorsScroll.panGestureRecognizer.state == .changed {
                self.penDock.colorsScroll.panGestureRecognizer.isEnabled = false
                self.penDock.colorsScroll.panGestureRecognizer.isEnabled = true
                self.penDock.colorsScroll.setContentOffset(self.penColorsScrollStartOffset, animated: false)
            }
        }
        floatingBar.addGestureRecognizer(dockHold)
        dockHold.delegate = self
        dockHoldRecognizer = dockHold
        // The green bars cover the dock as it exits/enters the top edge.
        insertSubview(floatingBar, belowSubview: barContainer)
        // V102 (#15): Unified white sticky top bar matching Bar 2's outward-curved edge
        // used when narrow multitasking widths would make Bar 3 touch the Undo/Redo bar.
        compactStickyBar3.isHidden = true
        compactStickyBar3.backgroundColor = .clear
        compactStickyShape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        compactStickyShape.shadowColor = UIColor.black.cgColor
        compactStickyShape.shadowOpacity = 0.14
        compactStickyShape.shadowRadius = 8
        compactStickyShape.shadowOffset = CGSize(width: 0, height: 3)
        compactStickyBorder.fillColor = UIColor.clear.cgColor
        compactStickyBorder.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        compactStickyBorder.lineWidth = 1
        compactStickyBar3.layer.addSublayer(compactStickyShape)
        compactStickyBar3.layer.addSublayer(compactStickyBorder)
        compactStickyScroll.backgroundColor = .clear
        compactStickyScroll.showsHorizontalScrollIndicator = false
        compactStickyScroll.showsVerticalScrollIndicator = false
        compactStickyScroll.alwaysBounceHorizontal = true
        compactStickyScroll.delaysContentTouches = false
        compactStickyScroll.canCancelContentTouches = true
        compactStickyScroll.clipsToBounds = false
        compactStickyScroll.delegate = self
        compactStickyScrollMask.fillColor = UIColor.black.cgColor
        compactStickyScroll.layer.mask = compactStickyScrollMask
        compactStickyBar3.addSubview(compactStickyScroll)
        compactStickyBar3.scrollView = compactStickyScroll
        compactStickyDivider.backgroundColor = AppTheme.border
        compactStickyDivider.isUserInteractionEnabled = false
        compactStickyScroll.addSubview(compactStickyDivider)
        insertSubview(compactStickyBar3, belowSubview: barContainer)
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
        historyScrubRecognizer = scrub
        undoTimeline.isUserInteractionEnabled = false
        undoTimeline.isHidden = true
        historyBar.insertSubview(undoTimeline, at: 0)
        sheetBackdropView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        sheetBackdropView.alpha = 0
        sheetBackdropView.isHidden = true
        sheetBackdropView.isUserInteractionEnabled = false
        sheetBackdropView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(handleSheetBackdropTap)))
        addSubview(sheetBackdropView)
    }

    func setupPopoversAndBar2Chrome() {
        configurePopover()
        popover.onSheetDismiss = { [weak self] in self?.closePopover(animated: true) }
        popover.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        penBubble.clipsContentToBody = true
        penBubble.isHidden = true
        penBubble.onSheetDismiss = { [weak self] in self?.closePenPanel(animated: true) }
        penBubble.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        addSubview(penBubble)
        preparedPanel.onSheetDismiss = { [weak self] in self?.closePreparedPanel(restoreTool: true) }
        preparedPanel.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        arrowheadSheetBubble.isBottomSheet = true
        arrowheadSheetBubble.isHidden = true
        arrowheadSheetBubble.onSheetDismiss = { [weak self] in self?.closeArrowheadBar(animated: true) }
        arrowheadSheetBubble.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        addSubview(arrowheadSheetBubble)
        sidebarSheetBubble.isBottomSheet = true
        sidebarSheetBubble.isHidden = true
        sidebarSheetBubble.onSheetDismiss = { [weak self] in self?.setSidebarOpen(false, animated: true) }
        sidebarSheetBubble.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        addSubview(sidebarSheetBubble)
        let dismiss = OutsidePopoverTouch(target: nil, action: nil)
        dismiss.cancelsTouchesInView = false
        dismiss.delaysTouchesBegan = false
        dismiss.outsideTouch = { [weak self] touch, point in
            self?.handleOutsidePopoverTouchBegin(touch, at: point)
        }
        dismiss.outsideTouchMoved = { [weak self] touch, point in
            guard let self else { return }
            let key = ObjectIdentifier(touch)
            guard let startPt = self.outsidePopoverPendingOpenerTouches[key] else { return }
            if hypot(point.x - startPt.x, point.y - startPt.y) > 6 {
                self.outsidePopoverPendingOpenerTouches.removeValue(forKey: key)
                let hasTopPopup = self.penPanel != nil || self.openPopover != nil ||
                    self.preparedPanelKind != nil || self.arrowheadBarPopover != nil ||
                    self.activeSelectionSubmenuView != nil
                if hasTopPopup {
                    self.dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
                }
            }
        }
        addGestureRecognizer(dismiss)
        // The upper bar's real circular corners reveal the light green bar underneath.
        barContainer.addSubview(lowerBar)
        barContainer.addSubview(upperBar)
        setupBar2ScrollAndTiles()
        setupBar2NavAndHomeButtons()
        setupBar2TabsAndTools()
    }

    private func handleOutsidePopoverTouchBegin(_ touch: UITouch, at point: CGPoint) {
        if !squeezeRing.isHidden {
            if isSqueezeMoveDragging || squeezeRing.isHistoryScrubbing { return }
            let ringPt = squeezeRing.convert(point, from: self)
            if squeezeRing.containsArcPoint(ringPt) {
                return
            }
            if touch.type != .pencil {
                let isRestingPalm = touch.majorRadius >= 44 || activePencil != nil
                if isRestingPalm {
                    return
                }
            }
            hideSqueezeRing()
        }
        if penPanel != nil, let source = penSource,
           penBubble.frame.contains(point),
           source.convert(source.bounds, to: self).insetBy(dx: -8, dy: -8).contains(point),
           !(touch.view?.isDescendant(of: source) ?? false) {
            var hitsBubbleControl = false
            var responder: UIView? = touch.view
            while let current = responder {
                if current === penBubble { break }
                if current is UIControl { hitsBubbleControl = true; break }
                responder = current.superview
            }
            if !hitsBubbleControl {
                closePenPanel(animated: true)
                return
            }
        }
        let onOpenBubble =
            (penPanel != nil && (touch.view?.isDescendant(of: penBubble) == true ||
                penBubble.frame.contains(point))) ||
            (openPopover != nil && (touch.view?.isDescendant(of: popover) == true ||
                popover.frame.contains(point))) ||
            (preparedPanelKind != nil && (touch.view?.isDescendant(of: preparedPanel) == true ||
                preparedPanel.frame.contains(point)))
        let onArrowheadBar = (arrowheadBarPopover.map { bar in
            !bar.isHidden && (touch.view?.isDescendant(of: bar) == true ||
                bar.convert(bar.bounds, to: self).contains(point))
        } ?? false) || (!arrowheadSheetBubble.isHidden &&
            (touch.view?.isDescendant(of: arrowheadSheetBubble) == true ||
             arrowheadSheetBubble.frame.contains(point)))
        let onSubmenuFlyout = activeSelectionSubmenuView.map { sub in
            sub.superview != nil && !sub.isHidden &&
            (touch.view?.isDescendant(of: sub) == true || sub.frame.contains(point))
        } ?? false
        let onSidebarSheet = isSidebarOpen && sidebarPresentedAsSheet &&
            (touch.view?.isDescendant(of: sidebarSheetBubble) == true ||
             sidebarSheetBubble.frame.contains(point))
        let hasTopPopup = penPanel != nil || openPopover != nil ||
            preparedPanelKind != nil || arrowheadBarPopover != nil ||
            activeSelectionSubmenuView != nil
        if onOpenBubble || onArrowheadBar || onSubmenuFlyout { return }
        if hasTopPopup {
            let openers: [UIView] = [
                penPanel != nil ? penSource : nil,
                openPopover.flatMap { kind -> UIView? in
                    switch kind {
                    case .laser: return preparedButtons.first(where: { $0.0 == .laser })?.1
                    case .modes: return modeButton
                    case .controls: return controlsButton
                    case .lasso: return lassoButton
                    }
                },
                preparedPanelKind.flatMap { kind in
                    preparedButtons.first(where: { $0.0 == kind })?.1
                },
                arrowheadBarPopover != nil ? arrowheadBarAnchor : nil
            ].compactMap { $0 }
            let onExactOpener = openers.contains { opener in
                !opener.isHidden &&
                (touch.view?.isDescendant(of: opener) == true ||
                 opener.convert(opener.bounds, to: self).contains(point))
            }
            if onExactOpener {
                outsidePopoverPendingOpenerTouches[ObjectIdentifier(touch)] = point
                return
            }
        }
        if onSidebarSheet && !hasTopPopup { return }
        let hasAnyPopup = hasTopPopup || (isSidebarOpen && sidebarPresentedAsSheet)
        guard hasAnyPopup else { return }
        dismissPopoversFromOutsideTap(touch: touch, at: point, onSidebarSheet: onSidebarSheet, hasTopPopup: hasTopPopup)
    }

    private func dismissPopoversFromOutsideTap(touch: UITouch,
                                               at point: CGPoint,
                                               onSidebarSheet: Bool,
                                               hasTopPopup: Bool) {
        let isSidebarPopup = penPanel is SidebarPageMenuPopoverViewController ||
            penPanel is BubbleConfirmPopoverViewController ||
            penPanel is BubbleTextInputPopoverViewController
        let onToolbar = [barContainer, compactStickyScroll, floatingBar,
                         historyBar, timerBar, selectionBar].contains { surface in
            !surface.isHidden && (surface !== compactStickyScroll || !compactStickyBar3.isHidden) &&
                (touch.view?.isDescendant(of: surface) == true ||
                surface.convert(surface.bounds, to: self).contains(point))
        }
        if touch.type == .pencil {
            if !onToolbar &&
               (canvasRect.contains(point) || onSidebarSheet ||
                ((isSidebarOpen || pagesWindowOverlay != nil) && isSidebarPopup)) &&
               !draggingFloating {
                consumedWindowTouches.insert(touch)
            }
            closeTopPopoversOrAll(onSidebarSheet: onSidebarSheet, hasTopPopup: hasTopPopup)
            if !onToolbar {
                suppressHoverUntilLift = true
                windowDismissalLiftObserved = false
                dismissedHoverPoint = point
                hoverExpiry?.invalidate()
                hoverActive = false
                suppressWindowHoverImmediately()
                updateHoverCursor()
            }
            return
        }
        let isPalmDuringPencilPopover = touch.majorRadius >= 34 || activePencil != nil ||
            (hoverActive && CACurrentMediaTime() < pencilIntentUntil &&
             penPanel != nil &&
             penBubble.frame.insetBy(dx: -54, dy: -54).contains(pencilPosition))
        if isPalmDuringPencilPopover { return }
        closeTopPopoversOrAll(onSidebarSheet: onSidebarSheet, hasTopPopup: hasTopPopup)
    }

    private func closeTopPopoversOrAll(onSidebarSheet: Bool, hasTopPopup: Bool) {
        if onSidebarSheet && hasTopPopup {
            if penPanel != nil { closePenPanel(animated: true) }
            if openPopover != nil { closePopover(animated: true) }
            if preparedPanelKind != nil { closePreparedPanel(restoreTool: true) }
            if arrowheadBarPopover != nil { closeArrowheadBar(animated: true) }
            activeSelectionSubmenuView?.removeFromSuperview()
            activeSelectionSubmenuView = nil
        } else {
            dismissAllOpenPopovers(animated: true, restorePreparedTool: true)
        }
    }

    private func setupBar2ScrollAndTiles() {
        // V102 (#14): Unified horizontal scroll container hosting all Bar 2 controls so
        // full-screen iPad stays pixel-identical while compact multitasking scrolls smoothly.
        bar2ScrollView.backgroundColor = .clear
        bar2ScrollView.showsHorizontalScrollIndicator = false
        bar2ScrollView.showsVerticalScrollIndicator = false
        bar2ScrollView.alwaysBounceHorizontal = true
        bar2ScrollView.delaysContentTouches = false
        bar2ScrollView.canCancelContentTouches = true
        bar2ScrollView.clipsToBounds = true
        bar2ScrollView.isScrollEnabled = false
        bar2ScrollView.scrollsToTop = false
        bar2ScrollView.delegate = self
        compactStickyScroll.scrollsToTop = false
        floatingBarScroll.scrollsToTop = false
        floatingBarScroll.delegate = self
        penDock.colorsScroll.scrollsToTop = false
        penDock.colorsScroll.delegate = self
        lowerBar.addSubview(bar2ScrollView)
        barContainer.bar2ScrollView = bar2ScrollView
        bar2CompactLeftDivider.backgroundColor = AppTheme.border
        bar2CompactLeftDivider.isHidden = true
        bar2CompactLeftDivider.isUserInteractionEnabled = false
        bar2ScrollView.addSubview(bar2CompactLeftDivider)
        bar2CompactRightDivider.backgroundColor = AppTheme.border
        bar2CompactRightDivider.isHidden = true
        bar2CompactRightDivider.isUserInteractionEnabled = false
        bar2ScrollView.addSubview(bar2CompactRightDivider)
        // V96 (#11) & V104 (#9/#16) & V105 (#20): White selection tiles behind Sidebar, Add Page,
        // Share, More (`…`), Zoom View, Ruler, and Timer while active/open.
        for tile in [sidebarSelectedTile, addPageSelectedTile, shareSelectedTile, moreSelectedTile,
                     zoomViewSelectedTile, timerSelectedTile, rulerSelectedTile] {
            tile.backgroundColor = .white
            tile.layer.cornerRadius = 13
            tile.alpha = 0
            tile.isUserInteractionEnabled = false
            bar2ScrollView.addSubview(tile)
        }
    }

    private func setupBar2NavAndHomeButtons() {
        let leftNames = ["B01SidebarBlack", "B01SearchBlack", "B01WorldBlack", "B01ReadModeBlack"]
        let rightNames = ["B01AddPageBlack", "B01ShareBlack", "B01MoreBlack"]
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
                let isAddPageBtn = (button === bar2Right[0])
                let isShareBtn = (button === bar2Right[1])
                let isMoreBtn = (button === bar2Right[2])
                if isSidebarBtn || isReadOnlyBtn || isAddPageBtn || isShareBtn || isMoreBtn {
                    button.suppressPressFlash = true
                    button.animatePressScale = true
                }
                if isSidebarBtn {
                    button.onPressedChange = { [weak self] in self?.updateSidebarTilePress() }
                }
                if isAddPageBtn {
                    button.onPressedChange = { [weak self] in self?.updateAddPageTilePress() }
                }
                if isShareBtn {
                    button.onPressedChange = { [weak self] in self?.updateShareTilePress() }
                }
                if isMoreBtn {
                    button.onPressedChange = { [weak self] in self?.updateMoreTilePress() }
                }
                if isReadOnlyBtn {
                    // V96 (#1): Animate the entire Read-Only pill (including white background) on tap.
                    button.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
                }
                button.accessibilityLabel = (isSidebarBtn || isReadOnlyBtn || isAddPageBtn || isShareBtn || isMoreBtn)
                    ? labels[index]
                    : (labels[index] + " (noch ohne Funktion)")
                button.layer.cornerRadius = 10
                button.onActivation = { [weak self] view, pencil in
                    guard let self, !self.isAnyToolbarScrolling else { return }
                    self.buttonFeedback(view, wasPencil: pencil)
                    if isSidebarBtn {
                        self.toggleSidebar()
                    } else if isReadOnlyBtn {
                        self.toggleReadOnlyMode()
                    } else if isAddPageBtn {
                        self.toggleAddPagePopover()
                    } else if isShareBtn {
                        self.toggleSharePopover()
                    } else if isMoreBtn {
                        self.toggleMorePopover()
                    }
                }
                // V105 (#4): Never emit passive hover haptics on Bar 2 buttons (especially during scroll)!
                bar2ScrollView.addSubview(button)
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
        // V105 (#4): No unwanted hover/tap haptics on placeholder Home button.
        upperBar.addSubview(homeButton)
        // V105 (#24): Small round gray down-arrow button shown top-left (Home spot) while top bars are hidden.
        revealTopBarButton.setImage(
            UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)),
            for: .normal)
        revealTopBarButton.tintColor = UIColor.label.withAlphaComponent(0.82)
        revealTopBarButton.restingColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
        revealTopBarButton.hoverSurfaceColor = UIColor.tertiarySystemBackground
        revealTopBarButton.pressedSurfaceColor = AppTheme.pressed
        revealTopBarButton.layer.cornerRadius = 16
        revealTopBarButton.layer.borderWidth = 0.8
        revealTopBarButton.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        revealTopBarButton.layer.shadowColor = UIColor.black.cgColor
        revealTopBarButton.layer.shadowOpacity = 0.16
        revealTopBarButton.layer.shadowRadius = 6
        revealTopBarButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        revealTopBarButton.animatePressScale = true
        revealTopBarButton.isHidden = true
        revealTopBarButton.alpha = 0
        revealTopBarButton.accessibilityLabel = "Obere Leiste einblenden"
        revealTopBarButton.addTarget(self, action: #selector(revealTopBarsTapped), for: .touchUpInside)
        addSubview(revealTopBarButton)
    }

    private func setupBar2TabsAndTools() {
        // V170 / V172 (#7): Horizontally scrollable Bar 1 tabs hosted directly on `barContainer`
        // (not `upperBar`, whose `isUserInteractionEnabled = false` blocked scroll gestures).
        bar1TabsScrollView.backgroundColor = .clear
        bar1TabsScrollView.showsHorizontalScrollIndicator = false
        bar1TabsScrollView.showsVerticalScrollIndicator = false
        bar1TabsScrollView.alwaysBounceHorizontal = true
        bar1TabsScrollView.delaysContentTouches = false
        bar1TabsScrollView.canCancelContentTouches = true
        bar1TabsScrollView.clipsToBounds = true
        bar1TabsScrollView.scrollsToTop = false
        bar1TabsScrollView.isScrollEnabled = true
        bar1TabsScrollView.panGestureRecognizer.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        bar1TabsScrollView.delegate = self
        barContainer.addSubview(bar1TabsScrollView)
        barContainer.bar1TabsScrollView = bar1TabsScrollView
        let tabReorder = UILongPressGestureRecognizer(target: self, action: #selector(handleBar1TabReorder(_:)))
        tabReorder.minimumPressDuration = 0.28
        tabReorder.cancelsTouchesInView = false
        tabReorder.delegate = self
        bar1TabsScrollView.addGestureRecognizer(tabReorder)
        bar1TabReorderRecognizer = tabReorder
        initializeBar1TabsIfNeeded()
        rebuildBar1TabViews()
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
        bar2ScrollView.addSubview(lassoDivider)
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
            bar2ScrollView.addSubview(plate) // Dark translucent frame stays BEHIND the white tile.
        }
        lassoButton.hoverFrame = lassoHoverFrame
        penButton.hoverFrame = penHoverFrame
        eraserButton.hoverFrame = eraserHoverFrame
        lassoButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        penButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        eraserButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        bar2ScrollView.addSubview(selectedTile)
        bar2ScrollView.addSubview(lassoButton)
        bar2ScrollView.addSubview(penButton)
        bar2ScrollView.addSubview(eraserButton)
        for (kind, button) in preparedButtons {
            button.setArtwork(BlattwerkArtwork.image(kind.icon, selected: false,
                traits: UITraitCollection(userInterfaceStyle: .light)))
            button.accessibilityLabel = kind.title + (kind == .laser ? " – Fenster" : " – noch ohne Funktion")
            button.layer.cornerRadius = 10
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button, !self.isAnyToolbarScrolling else { return }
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
            bar2ScrollView.addSubview(hover)
            button.hoverFrame = hover
            button.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
            bar2ScrollView.addSubview(button)
        }
        // V97 (#17) / V98 (#12): Divider right of Laser Pointer + utility buttons with haptics
        // (Zoomansicht, Lineal, Tabelle [via PreparedTool.table], Zeitmesser).
        rightToolsDivider.backgroundColor = AppTheme.border
        bar2ScrollView.addSubview(rightToolsDivider)
        for (kind, button) in bar2UtilityButtons {
            button.setArtwork(UIImage(named: kind.blackIcon, in: .module, compatibleWith: nil))
            button.accessibilityLabel = kind.title
            button.layer.cornerRadius = 10
            if kind == .timer {
                button.onPressedChange = { [weak self] in self?.updateTimerTilePress() }
            } else if kind == .ruler {
                button.onPressedChange = { [weak self] in self?.updateRulerTilePress() }
            } else if kind == .zoomView {
                button.onPressedChange = { [weak self] in self?.updateZoomViewTilePress() }
            }
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button, !self.isAnyToolbarScrolling else { return }
                self.buttonFeedback(button, wasPencil: button.wasPressedByPencil)
                if kind == .timer {
                    self.toggleTimerBar(animated: true)
                } else if kind == .ruler {
                    self.toggleRuler(animated: true)
                } else if kind == .zoomView {
                    self.toggleZoomView(animated: true)
                }
            }, for: .touchUpInside)
            let hover = UIView()
            hover.backgroundColor = AppTheme.toolHover
            hover.layer.cornerRadius = 13
            hover.alpha = 0
            hover.isUserInteractionEnabled = false
            bar2UtilityHoverFrames.append(hover)
            bar2ScrollView.addSubview(hover)
            button.hoverFrame = hover
            bar2ScrollView.addSubview(button)
        }
        bar2ScrollView.insertSubview(selectedTile, belowSubview: bar2Left[0])
        bar2ScrollView.insertSubview(addPageSelectedTile, belowSubview: bar2Right[0])
        bar2ScrollView.insertSubview(shareSelectedTile, belowSubview: bar2Right[1])
        bar2ScrollView.insertSubview(moreSelectedTile, belowSubview: bar2Right[2])
        if let zoomBtn = bar2UtilityButtons.first(where: { $0.0 == .zoomView })?.1 {
            bar2ScrollView.insertSubview(zoomViewSelectedTile, belowSubview: zoomBtn)
        }
        if let timerBtn = bar2UtilityButtons.first(where: { $0.0 == .timer })?.1 {
            bar2ScrollView.insertSubview(timerSelectedTile, belowSubview: timerBtn)
        }
        if let rulerBtn = bar2UtilityButtons.first(where: { $0.0 == .ruler })?.1 {
            bar2ScrollView.insertSubview(rulerSelectedTile, belowSubview: rulerBtn)
        }
        barContainer.extraButtons.append(contentsOf: preparedButtons.map { $0.1 })
        barContainer.extraButtons.append(contentsOf: bar2UtilityButtons.map { $0.1 })
        barContainer.extraButtons.append(normalOverflowButton)
        barContainer.extraButtons.append(accessoryOverflowButton)
        barContainer.lassoButton = lassoButton
        barContainer.penButton = penButton
        barContainer.eraserButton = eraserButton
        normalOverflowButton.accessibilityLabel = "Weitere Werkzeuge"
        normalOverflowButton.addTarget(self, action: #selector(handleNormalOverflowTapped(_:)), for: .touchUpInside)
        bar2ScrollView.addSubview(normalOverflowButton)
        accessoryOverflowButton.accessibilityLabel = "Weitere Hilfsmittel"
        accessoryOverflowButton.addTarget(self, action: #selector(handleAccessoryOverflowTapped(_:)), for: .touchUpInside)
        bar2ScrollView.addSubview(accessoryOverflowButton)
        bar2ToolbarObserver = NotificationCenter.default.addObserver(
            forName: AppSettingsStore.toolbarLayoutDidChangeNotification,
            object: nil,
            queue: .main) { [weak self] _ in
            self?.syncBar2CustomToolbarState(animated: true, fromSettingsChange: true)
        }
        syncBar2CustomToolbarState(animated: false, fromSettingsChange: false)
        refreshSelection()
    }

    func setupTimerRulerAndZoomView() {
        // V100 (#13) & V101 (#8): Floating Zeitmesser bar sliding right-to-left directly
        // behind Bar 2's right corner, matching HistoryBarView's design & screen margins.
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
        timerBar.onPlayStarted = { [weak self] in
            guard let self else { return }
            if self.penPanel is TimerSettingsPopoverViewController {
                self.closePenPanel(animated: true)
            }
        }
        timerBar.onCloseTapped = { [weak self] _ in
            self?.setTimerBarVisible(false, animated: true)
        }
        timerBar.onActionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        insertSubview(timerBar, belowSubview: barContainer)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTimerFinished),
            name: TimerEngine.didFinishNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleNotebookMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil)
        let restoredTimerVisible = UserDefaults.standard.bool(forKey: "goodnotes.timerBarVisible")
        if TimerEngine.shared.consumeAutoShowOnLaunch() || restoredTimerVisible {
            isTimerBarVisible = true
            UserDefaults.standard.set(true, forKey: "goodnotes.timerBarVisible")
            timerBar.isHidden = false
            timerBar.alpha = 1
            timerSelectedTile.alpha = 1
            squeezeRing.isTimerActive = true
            refreshBar2UtilityActiveIcons()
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
        // V101 (#13): Lineal sits strictly ABOVE everything on the canvas (even Laser Pointer)
        // and strictly BELOW all Bars, Popovers, Sidebar, and Squeeze Bar!
        rulerOverlay.isHidden = true
        rulerOverlay.alpha = 0
        insertSubview(rulerOverlay, aboveSubview: laserOverlay)
        let rulerGR = RulerGestureRecognizer(target: nil, action: nil)
        rulerGR.rulerView = rulerOverlay
        rulerGR.shouldAllowStart = { [weak self] in
            guard let self else { return false }
            return !self.hasActiveModalWindow && !self.isAnyActivePencilCanvasGesture
        }
        // V105 (#1): Ruler behind Bar 1/2/3, History, Timer, Lasso Bar, Sidebar, Squeeze Bar, or
        // popovers MUST NEVER intercept or block taps on foreground UI controls!
        rulerGR.shouldIgnoreTouchAtPoint = { [weak self] point in
            guard let self else { return false }
            let foregroundSurfaces: [UIView] = [
                self.barContainer, self.compactStickyBar3, self.floatingBar,
                self.historyBar, self.timerBar, self.selectionBar,
                self.revealTopBarButton, self.penBubble, self.popover,
                self.preparedPanel, self.pagesSidebar, self.sidebarSheetBubble,
                self.arrowheadSheetBubble, self.zoomViewPanel
            ]
            for surface in foregroundSurfaces {
                guard !surface.isHidden, surface.alpha > 0.01 else { continue }
                let rect = surface.convert(surface.bounds, to: self)
                if rect.contains(point) { return true }
            }
            if let arrowBar = self.arrowheadBarPopover, !arrowBar.isHidden, arrowBar.alpha > 0.01 {
                if arrowBar.convert(arrowBar.bounds, to: self).contains(point) { return true }
            }
            if !self.squeezeRing.isHidden && self.squeezeRing.alpha > 0.01 {
                let ringPt = self.squeezeRing.convert(point, from: self)
                if self.squeezeRing.containsArcPoint(ringPt) { return true }
            }
            return false
        }
        rulerGR.onSnapFeedback = { [weak self] in
            guard let self else { return }
            self.legacyFeedback.selectionChanged()
            self.legacyFeedback.prepare()
        }
        addGestureRecognizer(rulerGR)
        rulerGesture = rulerGR
        // V104 (#16): Zoom View Mode overlays (upper green box/margin + bottom Zoom Panel).
        // Positioned above canvas & laser, strictly below toolbars, popovers, Sidebar, and Squeeze Bar.
        zoomOverviewOverlay.isHidden = true
        zoomOverviewOverlay.alpha = 0
        insertSubview(zoomOverviewOverlay, aboveSubview: rulerOverlay)
        zoomViewPanel.isHidden = true
        zoomViewPanel.alpha = 0
        insertSubview(zoomViewPanel, aboveSubview: zoomOverviewOverlay)
        configureZoomViewCallbacks()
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
            // V105 (#19): Locked Images & Locked Text Boxes stay at their exact Layer 1 Z-order!
            return self.page.strokes.contains {
                $0.isNote || $0.noteParent != nil || $0.isImage || $0.isText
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
    }

    func setupFingerScrollAndPaperHost() {
        fingerScrollView.backgroundColor = .clear
        fingerScrollView.isOpaque = false
        fingerScrollView.contentInsetAdjustmentBehavior = .never
        fingerScrollView.showsHorizontalScrollIndicator = false
        fingerScrollView.showsVerticalScrollIndicator = false
        fingerScrollView.delaysContentTouches = false
        fingerScrollView.clipsToBounds = true
        fingerScrollView.bounces = false
        fingerScrollView.bouncesZoom = false
        fingerScrollView.alwaysBounceHorizontal = true
        fingerScrollView.alwaysBounceVertical = true
        fingerScrollView.decelerationRate = .normal
        fingerScrollView.minimumZoomScale = 0.15
        fingerScrollView.scrollsToTop = false // V105 (#2): Tapping Bar 1 / status bar must NEVER scroll page to top!
        fingerScrollView.delegate = self
        fingerScrollView.panGestureRecognizer.isEnabled = false
        fingerScrollView.pinchGestureRecognizer?.isEnabled = false
        let ownPan = UIPanGestureRecognizer(target: self, action: #selector(handleOwnedPan(_:)))
        ownPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        ownPan.cancelsTouchesInView = false
        ownPan.delegate = self
        fingerScrollView.addGestureRecognizer(ownPan)
        ownedPan = ownPan
        let ownPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleOwnedPinch(_:)))
        ownPinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        ownPinch.cancelsTouchesInView = false
        ownPinch.delegate = self
        fingerScrollView.addGestureRecognizer(ownPinch)
        ownedPinch = ownPinch
        fingerScrollView.panGestureRecognizer.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.panGestureRecognizer.cancelsTouchesInView = false
        fingerScrollView.pinchGestureRecognizer?.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.pinchGestureRecognizer?.cancelsTouchesInView = false
        fingerScrollView.shouldTreatDirectTouchAsStylus = { [weak self] touch, event in
            guard let self else { return false }
            return CapacitiveTouchClassifier.isStylusOrPencil(
                touch, allTouches: event?.allTouches, activeStylusTouch: self.activeCapacitiveStylusTouch)
        }
        fingerScrollView.shouldIgnorePalmTouch = { [weak self] touch, event in
            guard let self else { return false }
            return CapacitiveTouchClassifier.isPalm(
                touch, allTouches: event?.allTouches, activeStylusTouch: self.activeCapacitiveStylusTouch)
        }
        fingerScrollView.shouldClaimDirectTouchAtPoint = { [weak self] scrollPoint in
            guard let self else { return false }
            let location = self.fingerScrollView.convert(scrollPoint, to: self)
            // V101 (#13): Finger touches on the Lineal move/rotate ONLY the ruler, never the page!
            if self.isRulerVisible && self.rulerOverlay.containsScreenPoint(location, extraPadding: 10) {
                return true
            }
            // V105 (#12 & #19): Never claim direct touches when 2-finger zoom is active or
            // when a locked Image/Text is preview-selected!
            guard !self.selectedIDs.isEmpty,
                  self.activePencil == nil,
                  !self.isLockedSelectionActive,
                  !self.fingerScrollView.isZooming,
                  (self.fingerScrollView.pinchGestureRecognizer?.numberOfTouches ?? 0) < 2 else {
                return false
            }
            if self.transformTouch?.type == .direct { return true }
            return self.pointHitsActiveSelectionControlOrBody(location)
        }
        let fingerTap = UITapGestureRecognizer(target: self, action: #selector(handleFingerCanvasTap(_:)))
        fingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerTap.cancelsTouchesInView = false
        fingerTap.delaysTouchesBegan = false
        fingerTap.delegate = self
        // Observe taps at the common ancestor: while a tool popover passes
        // canvas touches through, the scroll view is no longer the hit target.
        addGestureRecognizer(fingerTap)
        fingerTapRecognizer = fingerTap
        let fingerLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleFingerCanvasLongPress(_:)))
        fingerLongPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerLongPress.minimumPressDuration = 0.55
        fingerLongPress.allowableMovement = 8
        fingerLongPress.cancelsTouchesInView = false
        fingerLongPress.delaysTouchesBegan = false
        fingerLongPress.delegate = self
        fingerScrollView.addGestureRecognizer(fingerLongPress)
        // V103 (#16): `fingerScrollContent` is a transparent vertical multi-page stack
        // container; `activePaperSheet` is the live white sheet hosting PencilKit & live ink
        // at `documentLayout.localRect(forPage: activePageIndex)`, while other visible pages
        // use recycled lightweight `PassivePageSlotView` instances.
        fingerScrollContent.backgroundColor = .clear
        fingerScrollContent.isOpaque = false
        fingerScrollContent.clipsToBounds = false
        fingerScrollContent.isUserInteractionEnabled = false
        fingerScrollContent.layer.shadowOpacity = 0
        // V107 (#3): Backdrop shadow container stays permanently at Z-index 0 behind ALL pages
        // (passive + active) so focused pages NEVER cast shadows onto adjacent pages!
        pageShadowsContainer.backgroundColor = .clear
        pageShadowsContainer.isOpaque = false
        pageShadowsContainer.clipsToBounds = false
        pageShadowsContainer.isUserInteractionEnabled = false
        fingerScrollContent.addSubview(pageShadowsContainer)

        activePaperSheet.backgroundColor = .white
        activePaperSheet.isOpaque = false
        activePaperSheet.clipsToBounds = false
        activePaperSheet.isUserInteractionEnabled = false
        MultiPageShadowStyle.clear(from: activePaperSheet.layer)
        activePaperTemplateView.isUserInteractionEnabled = false
        activePaperTemplateView.template = pages[0].template
        activePaperSheet.addSubview(activePaperTemplateView)
        activePaperSheet.addSubview(pencilKitProjection)
        scrubPreviewOverlayView.backgroundColor = .clear
        scrubPreviewOverlayView.contentMode = .scaleToFill
        scrubPreviewOverlayView.isUserInteractionEnabled = false
        scrubPreviewOverlayView.isHidden = true
        activePaperSheet.addSubview(scrubPreviewOverlayView)
        activePageBridgeView.backgroundColor = .clear
        activePageBridgeView.contentMode = .scaleToFill
        activePageBridgeView.isUserInteractionEnabled = false
        activePageBridgeView.isHidden = true
        activePaperSheet.addSubview(activePageBridgeView)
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
        activePaperSheet.addSubview(lassoTransformClipContainer)
        fingerScrollContent.addSubview(activePaperSheet)
        fingerScrollView.addSubview(fingerScrollContent)
        // Reassert single ownership after the zoomable content is installed.
        // UIKit may configure its native recognizers while the zoom view is attached.
        fingerScrollView.panGestureRecognizer.isEnabled = false
        fingerScrollView.pinchGestureRecognizer?.isEnabled = false
        insertSubview(fingerScrollView, at: 0)
        // V136: invisible animation surface. It never draws or receives
        // touches; it only lets Core Animation interpolate the visible paper
        // rectangle in the same transaction as the native scroll view.
        paperMotion.hostView.frame = bounds
        insertSubview(paperMotion.hostView, at: 0)
        paperMotion.onDisplay = { [weak self] rect in
            self?.applyPaperMotionFrame(rect)
        }
        paperMotion.onFinish = { [weak self] in
            self?.finishPaperMotionIfNeeded()
        }
        if isMetalEngineActive {
            pencilKitProjection.metalScene = metalPageScene
            pencilKitProjection.onMetalSceneNeedsRender = { [weak self] sync in
                self?.renderMetalCanvases(syncWithTransaction: sync)
            }
            pencilKitProjection.onMetalLiveStateSyncRequested = { [weak self] in
                self?.syncMetalInteractiveStateAndRender()
            }
            pencilKitProjection.isHidden = true
            metalCanvasView.scene = metalPageScene
            // V133: the Metal canvas stays OUTSIDE the scroll content. A fixed clipping host
            // gives it a stable viewport while its layer is affine-transformed during a
            // gesture. This is not the V142 reparenting: the scroll view never transforms
            // the canvas, and the canvas keeps a constant drawable size.
            metalClipView.backgroundColor = .clear
            metalClipView.isOpaque = false
            metalClipView.clipsToBounds = true
            metalClipView.isUserInteractionEnabled = false
            insertSubview(metalClipView, aboveSubview: fingerScrollView)
            metalClipView.addSubview(metalCanvasView)
            zoomViewPanel.metalZoomCanvasView.scene = metalPageScene
            zoomViewPanel.metalZoomCanvasView.isHidden = false
            zoomViewPanel.zoomProjectionView.isHidden = true
            zoomViewPanel.liveOverlay.isHidden = true
        }
        selectionOverlay.isHidden = true
        if isMetalEngineActive {
            insertSubview(selectionOverlay, aboveSubview: metalClipView)
        } else {
            insertSubview(selectionOverlay, aboveSubview: fingerScrollView) // Custom Lasso stays above projected/live ink.
        }
        selectionBar.isHidden = true
        selectionBar.onAction = { [weak self] action in self?.performSelectionAction(action) }
        selectionBar.onScrollBegan = { [weak self] in
            guard let self else { return }
            // V102 (#13): Scrolling the Lasso Bar horizontally dismisses attached Lasso popovers.
            if self.penSelectionOnly, self.penPanel != nil {
                self.closePenPanel(animated: true)
            }
            if self.arrowheadBarPopover != nil {
                self.closeArrowheadBar(animated: true)
            }
        }
        selectionBar.menuProvider = { [weak self] in self?.selectionActionsMenu() ?? UIMenu(children: []) }
    }

    func setupSelectionBarGesturesAndSession() {
        // V105 (#15): Keep Lasso Action Bar strictly ABOVE the Ruler (and Zoom View) while still below toolbars/windows!
        insertSubview(selectionBar, aboveSubview: zoomViewPanel)
        copyNotice.text = "✓  Kopiert"
        copyNotice.font = AppTheme.futuraDemi(18)
        copyNotice.textColor = .white
        copyNotice.textAlignment = .center
        copyNotice.numberOfLines = 0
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
}

// MARK: - NotebookChromeViews.swift

final class TouchBlockingBarView: UIView {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

final class HistoryBarView: UIView {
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

final class HistoryButton: UIButton {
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
final class ToolButton: UIButton {
    private let glyph = UIImageView()
    var artworkImage: UIImage? { glyph.image }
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
final class Bar2OverflowChevronButton: UIButton {
    var wasPressedByPencil = false
    private var isHovering = false
    private let chevronView = UIImageView()

    init(kindLabel: String) {
        super.init(frame: .zero)
        accessibilityLabel = kindLabel + " öffnen"
        backgroundColor = UIColor.black.withAlphaComponent(0.32)
        layer.cornerCurve = .continuous

        let cfg = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold)
        chevronView.image = UIImage(systemName: "chevron.down", withConfiguration: cfg)
        chevronView.tintColor = .white
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(kindLabel:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
        let iconSize: CGFloat = 14
        chevronView.frame = CGRect(
            x: (bounds.width - iconSize) * 0.5,
            y: (bounds.height - iconSize) * 0.5 + 0.5,
            width: iconSize,
            height: iconSize)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
        updateVisual(animated: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        updateVisual(animated: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        updateVisual(animated: true)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = gesture.state == .began || gesture.state == .changed
        guard hovered != isHovering else { return }
        isHovering = hovered
        updateVisual(animated: true)
    }

    private func updateVisual(animated: Bool) {
        let active = isHighlighted || isHovering
        let targetBg = UIColor.black.withAlphaComponent(isHighlighted ? 0.56 : (isHovering ? 0.46 : 0.32))
        let targetScale: CGFloat = isHighlighted ? 1.15 : (isHovering ? 1.10 : 1.0)
        let apply = {
            self.backgroundColor = targetBg
            self.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
            self.chevronView.alpha = active ? 1.0 : 0.92
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }
}

/// Finger pan/pinch is handled entirely by UIKit's UIScrollView. Pencil and
/// explicit modal interactions pass straight through to NotebookView.
final class FingerCanvasScrollView: UIScrollView {
    var shouldPassThroughAllTouches = false
    var shouldBlockFingerNavigation = false
    var allowsPencilScrolling = false
    var shouldClaimDirectTouchAtPoint: ((CGPoint) -> Bool)?
    var shouldTreatDirectTouchAsStylus: ((UITouch, UIEvent?) -> Bool)?
    var shouldIgnorePalmTouch: ((UITouch, UIEvent?) -> Bool)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        panGestureRecognizer.isEnabled = false
        pinchGestureRecognizer?.isEnabled = false
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer ||
           gestureRecognizer === pinchGestureRecognizer {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if shouldPassThroughAllTouches || shouldBlockFingerNavigation { return nil }
        if !allowsPencilScrolling, let touches = event?.allTouches,
           touches.contains(where: {
               $0.type == .pencil ||
               (shouldTreatDirectTouchAsStylus?($0, event) ?? false) ||
               (shouldIgnorePalmTouch?($0, event) ?? false)
           }) { return nil }
        // V91 (#40): Never swallow a 2-finger pinch inside a Lasso selection —
        // let UIScrollView handle native 2-finger zoom directly!
        let activeDirectCount = event?.allTouches?.filter {
            $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled &&
            !(shouldIgnorePalmTouch?($0, event) ?? false)
        }.count ?? 0
        if activeDirectCount < 2,
           let shouldClaim = shouldClaimDirectTouchAtPoint, shouldClaim(point) { return nil }
        return super.hitTest(point, with: event)
    }

    /// `hitTest` cannot always see the touch that is currently being routed.
    /// Forwarding Pencil / capacitive-stylus touches explicitly guarantees that writing
    /// never dies just because this transparent navigation layer owns the finger gestures.
    private func splitTouches(_ touches: Set<UITouch>, event: UIEvent?) -> (stylus: Set<UITouch>, fingers: Set<UITouch>) {
        var stylus: Set<UITouch> = []
        var fingers: Set<UITouch> = []
        for t in touches {
            if t.type == .pencil || (!allowsPencilScrolling && (shouldTreatDirectTouchAsStylus?(t, event) ?? false)) {
                stylus.insert(t)
            } else if shouldIgnorePalmTouch?(t, event) ?? false {
                // Drop resting palm contacts completely so they never pan/zoom.
                continue
            } else {
                fingers.insert(t)
            }
        }
        return (stylus, fingers)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesBegan(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesBegan(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesBegan(parts.fingers, with: event) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesMoved(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesMoved(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesMoved(parts.fingers, with: event) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesEnded(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesEnded(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesEnded(parts.fingers, with: event) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if allowsPencilScrolling { super.touchesCancelled(touches, with: event); return }
        let parts = splitTouches(touches, event: event)
        if !parts.stylus.isEmpty { next?.touchesCancelled(parts.stylus, with: event) }
        if !parts.fingers.isEmpty { super.touchesCancelled(parts.fingers, with: event) }
    }
}

final class ToolPreviewOverlay: UIView {
    var location: CGPoint = .zero
    var paper: CGRect = .zero
    var fullPage: CGRect = .zero
    var pencilAltitude: CGFloat = .pi / 2
    var pencilAzimuth: CGFloat = 0
    var pencilPressureEnabled = true
    var pencilTiltEnabled = true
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
                // V116 (#4): The hover dab must look like the real line. It now uses the
                // same mid force used for a normal press AND the same page-locked grain
                // tiling (`pageFrame`) as committed ink, so particle size, phase and
                // density match instead of showing an unrelated sparse stamp.
                ctx.setFillColor(inkColor.cgColor)
                PencilGrain.draw(in: ctx, at: location, diameter: inkDiameter,
                    altitude: pencilAltitude,
                    azimuth: pencilTiltEnabled ? pencilAzimuth : 0,
                    force: pencilPressureEnabled ? 0.48 : 0.60,
                    seed: grainSeed, particleScale: grainZoom,
                    densityScale: CGFloat(renderQuality.pencilGrainScale),
                    pressureEnabled: pencilPressureEnabled,
                    tiltEnabled: pencilTiltEnabled,
                    pageFrame: fullPage.width > 1 ? fullPage : nil)
                break
            }
            ctx.setFillColor(inkColor.withAlphaComponent(tool == .highlighter ? 0.5 : 0.9).cgColor)
            if tool == .tape {
                ctx.addPath(TapeNib.sweptPath(points: [location],
                                              height: max(8, inkDiameter), rolls: [nibRoll]))
                ctx.fillPath()
            } else if fountainNib {
                let hoverRefScale = fullPage.width > 1 ? (720.0 / fullPage.width) : 1.0
                let nib = FountainNib.sweptPath(points: [location],
                    forces: [fountainForce], rolls: [fountainRoll],
                    baseWidth: inkDiameter, pressure: fountainPressure,
                    rounding: fountainRounding, sharpness: fountainSharpness,
                    rotates: true, taperStart: false, taperEnd: false,
                    referenceScale: hoverRefScale)
                ctx.addPath(nib)
                ctx.fillPath()
            } else if markerRectangular {
                ctx.addPath(MarkerNib.sweptPath(points: [location],
                                                 inkWidth: inkDiameter, rolls: [nibRoll]))
                ctx.fillPath()
            } else {
                // Brush hover must show the same pressure-shaped stamp as the
                // first painted sample, not the unscaled base width.
                let hoverRefScale = fullPage.width > 1 ? (720.0 / fullPage.width) : 1.0
                let diameter = brushNib ? max(0.7, inkDiameter *
                    BrushNib.widthFactor(pressure: brushForce,
                                         sensitivity: brushPressure,
                                         baseWidthRef: inkDiameter * hoverRefScale)) : inkDiameter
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
final class PencilHoverOverlay: UIView {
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
struct LaserMark {
    var points: [CGPoint]
    let pointMode: Bool
    var pagePoints: [CGPoint]? = nil
    var pathBreaks: Set<Int> = []
    var width: CGFloat = 11
}

final class LaserOverlay: UIView {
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

// MARK: - NotebookPaperMotion.swift

// MARK: - V136: Unified paper motion
//
// UIScrollView/Core Animation owns the visible paper during zoom bounce,
// rubber-band release, inset/offset correction, sidebar/window layout and
// page jumps. The old implementation followed that motion with a display
// link and/or wrote destination geometry into overlays, which made paper and
// ink disagree for the duration of the animation.
//
// `PaperMotionLayer` exposes the visible paper rectangle as four animatable
// CALayer properties. Core Animation interpolates them in the SAME animation
// context as the native paper. A main-thread display link samples its current
// presentation for the consumers, because CA may call display() off-main.
// No second inset/offset spring is involved.
protocol PaperMotionDisplayTarget: AnyObject, CAAnimationDelegate {
    func paperMotionDisplay(_ rect: CGRect)
    func paperMotionAnimationStarted(key: String)
    func paperMotionAnimationStopped(key: String)
    var paperMotionGeneration: UInt64 { get }
    var paperMotionIsAnimating: Bool { get }
}

final class PaperMotionLayer: CALayer {
    @NSManaged var paperX: CGFloat
    @NSManaged var paperY: CGFloat
    @NSManaged var paperWidth: CGFloat
    @NSManaged var paperHeight: CGFloat

    weak var displayTarget: PaperMotionDisplayTarget?

    static let keys = ["paperX", "paperY", "paperWidth", "paperHeight"]

    override init() {
        super.init()
    }

    override init(layer: Any) {
        // The target belongs to the model layer only. Presentation copies do
        // not emit callbacks and must not access UIKit/coordinator references.
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override class func needsDisplay(forKey key: String) -> Bool {
        if keys.contains(key) { return true }
        return super.needsDisplay(forKey: key)
    }

    override class func defaultValue(forKey key: String) -> Any? {
        if keys.contains(key) { return CGFloat(0) }
        return super.defaultValue(forKey: key)
    }

    override func action(forKey event: String) -> CAAction? {
        guard PaperMotionLayer.keys.contains(event) else {
            return super.action(forKey: event)
        }
        // This action consults UIView and coordinator state, both main-thread-only.
        guard Thread.isMainThread else { return nil }
        // Do not request a presentation copy for an action-disabled write.
        if CATransaction.disableActions() { return nil }
        // Adopt the animation UIKit/Core Animation is already using for the
        // paper (bounds/position/transform). This is what keeps the consumers
        // in the same transaction instead of a guessed duration.
        // The layer is a UIView's backing layer, so ask the host view for
        // the action UIKit would use for a normal animatable property in the
        // CURRENT animation context. This is the supported bridge into
        // scrollViewDidZoom's one-shot bounce callback.
        let viewAction = (delegate as? UIView)?.action(for: self, forKey: "bounds") as? CAAnimation
        let contextAction = viewAction ??
            (super.action(forKey: event) as? CAAnimation) ??
            (super.action(forKey: "bounds") as? CAAnimation) ??
            (super.action(forKey: "position") as? CAAnimation) ??
            (super.action(forKey: "opacity") as? CAAnimation)
        var source = contextAction
        if source == nil {
            let inherited = UIView.inheritedAnimationDuration
            let timing = CATransaction.animationTimingFunction()
            guard inherited > 0.001 || timing != nil else { return nil }
            let duration = inherited > 0.001
                ? inherited : CATransaction.animationDuration()
            let fallback = CABasicAnimation(keyPath: event)
            fallback.duration = duration
            fallback.timingFunction = timing
            source = fallback
        }
        guard let animation = source?.copy() as? CABasicAnimation else { return nil }
        animation.keyPath = event
        animation.fromValue = (presentation() ?? self).value(forKey: event)
        animation.toValue = nil
        animation.isAdditive = false
        animation.isCumulative = false
        animation.delegate = displayTarget
        if let token = displayTarget?.paperMotionGeneration {
            animation.setValue(NSNumber(value: token),
                               forKey: "paperMotionGeneration")
        }
        displayTarget?.paperMotionAnimationStarted(key: event)
        return animation
    }

    override func display() {
        // Core Animation can invoke this on concurrent image-provider threads.
        // Never read coordinator state or mutate UIKit from this callback.
        // The main-thread display link below samples the presentation instead.
        super.display()
    }
}

final class PaperMotionHostView: UIView {
    override class var layerClass: AnyClass { PaperMotionLayer.self }
    var motionLayer: PaperMotionLayer { layer as! PaperMotionLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        motionLayer.contentsScale = UIScreen.main.scale
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}

final class PaperMotionCoordinator: NSObject, PaperMotionDisplayTarget {
    let hostView = PaperMotionHostView(frame: .zero)
    private var layer: PaperMotionLayer { hostView.motionLayer }

    private(set) var current: CGRect = .zero
    private(set) var target: CGRect = .zero
    private(set) var hasValidFrame = false
    private(set) var isAnimating = false

    /// V153 (#1 re-fix): The rectangle currently ON SCREEN — the live
    /// presentation sample while animating, otherwise the last committed
    /// (`current`) rect. This is the exact truth the per-frame consumers
    /// (`applyPaperMotionFrame`) receive, so a gesture anchor derived from
    /// it can never disagree with the visible paper.
    var displayedRect: CGRect? {
        guard hasValidFrame else { return nil }
        if isAnimating, let presentation = layer.presentation() {
            let rect = CGRect(x: presentation.paperX, y: presentation.paperY,
                              width: presentation.paperWidth,
                              height: presentation.paperHeight)
            if rect.width > 1, rect.height > 1,
               rect.minX.isFinite, rect.minY.isFinite {
                return rect
            }
        }
        return current
    }

    private var generation: UInt64 = 0
    private var startedKeys = Set<String>()
    private var pendingKeys = Set<String>()
    private var completion: (() -> Void)?
    private var presentationLink: CADisplayLink?

    var onDisplay: ((CGRect) -> Void)?
    var onFinish: (() -> Void)?

    override init() {
        super.init()
        layer.displayTarget = self
    }

    func setHostFrame(_ frame: CGRect) {
        guard hostView.frame != frame else { return }
        UIView.performWithoutAnimation {
            hostView.frame = frame
            layer.frame = hostView.bounds
        }
    }

    func setCurrent(_ rect: CGRect, notify: Bool) {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return }
        stopPresentationLink()
        generation &+= 1
        startedKeys.removeAll()
        pendingKeys.removeAll()
        completion = nil
        isAnimating = false
        current = rect
        target = rect
        hasValidFrame = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in PaperMotionLayer.keys {
            layer.removeAnimation(forKey: key)
        }
        layer.paperX = rect.minX
        layer.paperY = rect.minY
        layer.paperWidth = rect.width
        layer.paperHeight = rect.height
        CATransaction.commit()
        if notify { onDisplay?(rect) }
    }

    /// Sets the target inside the caller's current UIKit/CA animation context.
    /// Used by `scrollViewDidZoom`, sidebar/window layout and other native
    /// animations. If no action is produced, the target is committed on the
    /// next main-loop turn instead of leaving consumers in limbo.
    func animateInCurrentContext(to rect: CGRect, completion: (() -> Void)? = nil) {
        guard beginAnimation(to: rect, completion: completion) else { return }
        let token = generation
        writeTarget(rect)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token, self.isAnimating,
                  self.startedKeys.isEmpty else { return }
            self.finishAnimation()
        }
    }

    /// Starts a self-contained animation for app-driven motion (page jumps,
    /// zoom-box correction). When called from inside a UIKit animation block,
    /// it joins that block instead of creating a competing animation.
    func animate(to rect: CGRect, duration: TimeInterval,
                     beforeWrite: (() -> Void)? = nil,
                     completion: (() -> Void)? = nil) {
        if UIView.inheritedAnimationDuration > 0.001 {
            beforeWrite?()
            animateInCurrentContext(to: rect, completion: completion)
            return
        }
        guard beginAnimation(to: rect, completion: completion) else { return }
        let token = generation
        UIView.animate(
            withDuration: max(0.08, duration),
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]
        ) {
            beforeWrite?()
            self.writeTarget(rect)
        } completion: { [weak self] _ in
            guard let self, self.generation == token else { return }
            self.finishAnimation()
        }
    }

    private func beginAnimation(to rect: CGRect, completion: (() -> Void)?) -> Bool {
        guard rect.width.isFinite, rect.height.isFinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return false }
        if !hasValidFrame {
            setCurrent(rect, notify: true)
            completion?()
            onFinish?()
            return false
        }
        let changed = abs(rect.minX - current.minX) > 0.001 ||
            abs(rect.minY - current.minY) > 0.001 ||
            abs(rect.width - current.width) > 0.001 ||
            abs(rect.height - current.height) > 0.001
        guard changed else {
            target = rect
            completion?()
            onFinish?()
            return false
        }
        generation &+= 1
        startedKeys.removeAll()
        pendingKeys.removeAll()
        self.completion = completion
        isAnimating = true
        target = rect
        startPresentationLink()
        scheduleSafetyFinish(after: 1.5)
        return true
    }

    /// Mirrors the exact CAAnimation UIKit attached to the native paper.
    /// This is the preferred path for zoom bounce and rubber-band release:
    /// duration, timing curve and spring parameters are UIKit's own, so the
    /// consumers cannot drift or finish on a different frame.
    func animate(mirroring source: CAAnimation, to rect: CGRect,
                 completion: (() -> Void)? = nil) {
        guard beginAnimation(to: rect, completion: completion) else { return }
        let token = generation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in PaperMotionLayer.keys {
            let animation: CAAnimation
            if let property = source as? CABasicAnimation,
               let copy = property.copy() as? CABasicAnimation {
                copy.keyPath = key
                copy.fromValue = (layer.presentation() ?? layer).value(forKey: key)
                copy.toValue = targetValue(for: key, in: rect)
                copy.isAdditive = false
                copy.isCumulative = false
                animation = copy
            } else {
                let basic = CABasicAnimation(keyPath: key)
                let duration = source.duration > 0 ? source.duration : 0.25
                basic.duration = duration
                basic.beginTime = source.beginTime > 0
                    ? source.beginTime : CACurrentMediaTime()
                basic.timeOffset = source.timeOffset
                basic.repeatCount = source.repeatCount
                basic.repeatDuration = source.repeatDuration
                basic.autoreverses = source.autoreverses
                basic.fillMode = source.fillMode
                basic.timingFunction = source.timingFunction
                basic.fromValue = (layer.presentation() ?? layer).value(forKey: key)
                basic.toValue = targetValue(for: key, in: rect)
                animation = basic
            }
            animation.delegate = self
            animation.setValue(NSNumber(value: generation), forKey: "paperMotionGeneration")
            startedKeys.insert(key)
            pendingKeys.insert(key)
            layer.add(animation, forKey: key)
        }
        writeTarget(rect)
        CATransaction.commit()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token, self.isAnimating,
                  self.pendingKeys.isEmpty, !self.startedKeys.isEmpty else { return }
            self.finishAnimation()
        }
    }

    private func targetValue(for key: String, in rect: CGRect) -> CGFloat {
        switch key {
        case "paperX": return rect.minX
        case "paperY": return rect.minY
        case "paperWidth": return rect.width
        case "paperHeight": return rect.height
        default: return 0
        }
    }

    private func writeTarget(_ rect: CGRect) {
        layer.paperX = rect.minX
        layer.paperY = rect.minY
        layer.paperWidth = rect.width
        layer.paperHeight = rect.height
    }

    func cancel() {
        guard isAnimating else { return }
        let visible = layer.presentation().map { presentation in
            CGRect(x: presentation.paperX, y: presentation.paperY,
                   width: presentation.paperWidth, height: presentation.paperHeight)
        } ?? current
        setCurrent(visible, notify: false)
    }

    private func finishAnimation() {
        guard isAnimating else { return }
        stopPresentationLink()
        isAnimating = false
        safetyGeneration &+= 1
        current = target
        hasValidFrame = true
        startedKeys.removeAll()
        pendingKeys.removeAll()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in PaperMotionLayer.keys {
            layer.removeAnimation(forKey: key)
        }
        layer.paperX = target.minX
        layer.paperY = target.minY
        layer.paperWidth = target.width
        layer.paperHeight = target.height
        CATransaction.commit()
        let done = completion
        completion = nil
        done?()
        onFinish?()
    }

    private var safetyGeneration: UInt64 = 0

    private func scheduleSafetyFinish(after delay: TimeInterval) {
        safetyGeneration &+= 1
        let token = safetyGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.2, delay)) { [weak self] in
            guard let self, self.isAnimating,
                  self.safetyGeneration == token else { return }
            self.finishAnimation()
        }
    }

    // Core Animation's display callbacks may run concurrently off-main.
    // UIKit/Metal consumers and generation bookkeeping stay on main, with
    // at most one current presentation sample per display refresh.
    private func startPresentationLink() {
        stopPresentationLink()
        let link = CADisplayLink(target: self, selector: #selector(samplePresentation(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        presentationLink = link
    }

    private func stopPresentationLink() {
        presentationLink?.invalidate()
        presentationLink = nil
    }

    @objc private func samplePresentation(_ link: CADisplayLink) {
        guard isAnimating, let presentation = layer.presentation() else { return }
        paperMotionDisplay(CGRect(x: presentation.paperX, y: presentation.paperY,
                                  width: presentation.paperWidth, height: presentation.paperHeight))
    }

    // MARK: PaperMotionDisplayTarget

    var paperMotionGeneration: UInt64 { generation }
    var paperMotionIsAnimating: Bool { isAnimating }

    func paperMotionDisplay(_ rect: CGRect) {
        guard rect.width > 0, rect.height > 0,
              rect.minX.isFinite, rect.minY.isFinite else { return }
        current = rect
        hasValidFrame = true
        onDisplay?(rect)
    }

    func paperMotionAnimationStarted(key: String) {
        startedKeys.insert(key)
        pendingKeys.insert(key)
    }

    func paperMotionAnimationStopped(key: String) {
        pendingKeys.remove(key)
        guard isAnimating, !startedKeys.isEmpty, pendingKeys.isEmpty else {
            return
        }
        finishAnimation()
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.animationDidStop(anim, finished: flag) }
            return
        }
        guard flag, let key = (anim as? CAPropertyAnimation)?.keyPath else { return }
        if let token = (anim.value(forKey: "paperMotionGeneration") as? NSNumber)?.uint64Value,
           token != generation { return }
        paperMotionAnimationStopped(key: key)
    }
}
