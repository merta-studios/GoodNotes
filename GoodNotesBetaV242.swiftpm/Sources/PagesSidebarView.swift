import UIKit

/// V109 (#12): Persisted display presentation mode for the Pages overview (`Darstellung`).
enum PagesDisplayMode: String, CaseIterable {
    case small  // 3 columns in sidebar ("Klein")
    case large  // Default: 2 columns in sidebar ("Groß")
    case window // Centered modal window with 4 columns ("Fenster")

    var title: String {
        switch self {
        case .small: return "Klein"
        case .large: return "Groß"
        case .window: return "Fenster"
        }
    }

    var columnCount: Int {
        switch self {
        case .small: return 3
        case .large: return 2
        case .window: return 4
        }
    }

    private static let storageKey = "GoodNotesV109.PagesDisplayMode"

    static var persisted: PagesDisplayMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: storageKey),
                  let mode = PagesDisplayMode(rawValue: raw) else {
                return .large
            }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
        }
    }
}

/// V109 (#12): Exact Pages Sidebar & Modal Window ("Seiten" / "Gliederung") with:
/// - Liquid Glass close button + non-persisted Segmented Control ("Seiten" | "Gliederung")
/// - 3 equal-width green buttons ("Alle Seiten" menu, "Darstellung" menu [persisted], "Auswählen")
/// - Sharp-cornered shadow thumbnails with gapped green active-page border
/// - Bottom-left page number + bottom-right chevron menu ("In den Papierkorb" with `B01Delete` + confirm + Undo)
/// - `PenPaletteViewController`-style long-press drag-and-drop reordering with live empty-gap spring animations
/// - Dedicated Multi-Select mode with wide Liquid Glass "Alle auswählen"/"Alle abwählen" pill,
///   green checkmark exit button, placeholder icon+label action bar, and bottom-centered circular checkboxes.
final class PagesSidebarView: UIView, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    var onClose: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectPage: ((Int) -> Void)?
    /// V228 (#2): Suchtreffer gewählt — Host springt zur Seite, zentriert den
    /// Treffer auf der Zeichenfläche und lässt ihn pulsieren.
    /// V242 (#1): Der Host bekommt ALLE Vorkommens-Stellen dieser Sache.
    var onSelectSearchHit: ((_ pageIndex: Int, _ visionRects: [CGRect]) -> Void)?
    var onDeletePage: ((Int) -> Void)?
    var onMovePage: ((Int, Int) -> Void)?
    var onToggleBookmark: ((Int) -> Void)?
    /// Fires whenever the user switches `"Darstellung"` (`Klein` / `Groß` / `Fenster`).
    var onDisplayModeChanged: ((PagesDisplayMode) -> Void)?
    /// Fires when tapping the dashed photo-style "Add Page" box at the end of the grid.
    var onAddPageFromEndSlot: ((UIView) -> Void)?
    /// Optional legacy callbacks kept for compatibility.
    var onAddPageAtEnd: (() -> Void)?
    var onAddPageRelative: ((Int, PageInsertPosition) -> Void)?
    var onDuplicatePage: ((Int) -> Void)?
    var onRotatePage: ((Int, PageRotationDirection) -> Void)?
    var onChangeTemplate: ((Int) -> Void)?
    /// Opens the custom speech-bubble page menu anchored cleanly beside the card.
    var onRequestPageMenu: ((Int, UIView, UIView) -> Void)?
    /// Dismisses any open popover when starting a drag reorder in the sidebar.
    var onBeginDrag: (() -> Void)?
    /// Renames or removes a page's outline entry from the "Gliederung" tab.
    var onRenameOutline: ((Int, String) -> Void)?
    var onDeleteOutline: ((Int) -> Void)?
    /// Requests app-style bubble confirmation/text-input popovers from `NotebookView`.
    var onRequestConfirmDeletePage: ((Int, UIView) -> Void)?
    var onRequestRenameOutline: ((Int, String, UIView) -> Void)?
    /// Optional guard returning true when a page-jump animation is currently locked.
    var onShouldIgnorePageTap: (() -> Bool)?
    /// Multi-select action bar callbacks (Kopieren, Drehen, Exportieren, Löschen).
    var onCopySelectedPages: (([Int]) -> Void)?
    var onRotateSelectedPages: (([Int]) -> Void)?
    var onMoveSelectedPages: (([Int], UIView) -> Void)?
    var onExportSelectedPages: (([Int], UIView) -> Void)?
    var onDeleteSelectedPages: (([Int], UIView) -> Void)?

    /// Host view controller used to present the delete confirmation alert.
    weak var hostViewController: UIViewController?

    /// True when hosted inside a compact bottom slide-in sheet.
    /// V116 (#9): Dims & disables "Darstellung" while the sidebar is a forced bottom sheet.
    func setControlsLocked(_ locked: Bool) {
        guard sidebarControlsLocked != locked else { return }
        sidebarControlsLocked = locked
        displayButton.isEnabled = !locked
        displayButton.isUserInteractionEnabled = !locked
        displayButton.alpha = locked ? 0.38 : 1
        displayMenuTrigger.isEnabled = !locked
        displayMenuTrigger.isUserInteractionEnabled = !locked
        displayMenuTrigger.showsMenuAsPrimaryAction = !locked
    }

    var isSheetPresentation = false {
        didSet {
            updatePresentationChrome()
            setNeedsLayout()
        }
    }

    /// True when hosted as the large centered 4-column modal window (`Darstellung == .window`).
    var isWindowPresentation = false {
        didSet {
            updatePresentationChrome()
            setNeedsLayout()
        }
    }

    private(set) var displayMode: PagesDisplayMode = PagesDisplayMode.persisted

    /// V215 (#10): zweite Seitenleiste „Dokument durchsuchen" — SELBE Leiste
    /// (Klein/Groß/Fenster wie die Seitenleiste), anderer Inhalt: Titel „Dokument
    /// durchsuchen" + die grünen Buttons (Inhalt folgt später).
    var showingSearchPlaceholder: Bool = false {
        didSet {
            // V222 (#7d): kein `!= oldValue`-Guard mehr — auch ein erneutes Setzen auf
            // denselben Wert MUSS refreshen (staler Zustand = „öffnet manchmal
            // Dokument durchsuchen").
            // V221 (#9): „bei Lupe NUR Darstellung (KEINE Suchleiste, KEIN „Alle Seiten",
            // KEIN „Auswählen"); Stand wird nicht gespeichert; V220-P13 griff nicht!" —
            // ROOT CAUSE: updateModeVisibility() läuft bei JEDEM Refresh (update(),
            // applySearchFilter) und setzte Titel („Seiten") + Kartenraster wieder
            // sichtbar = „Lupe+Seitenleiste öffnen sich zusammen". Ab jetzt ist
            // updateModeVisibility() die Single Source of Truth für ALLE Sichtbarkeiten
            // des Such-Modus; dieses didSet persistiert und triggert nur noch.
            // V225 (#2a): „Seitenleiste flackert beim Klick NOCH (Behebe das endlich!)" —
            // beim ÖFFNEN lief dieser didSet-Pass (applySearchFilter/rebuildCards) NOCH
            // ZUSÄTZLICH zum `refreshPagesSidebar`-Pass von `setSidebarOpen` = zwei volle
            // Umlayouts pro Klick = sichtbares Flackern. Solange die Leiste NICHT sichtbar
            // ist, ist `refreshPagesSidebar` beim Öffnen die Single Source of Truth (inkl.
            // Modus-Sync `showingSearchPlaceholder = sidebarContentMode == .search`); der
            // V222-(#7d)-Refresh bei gleichem Wert bleibt für die SICHTBARE Leiste erhalten.
            // V226 (#2a): Zusätzlich zur `isHidden`-Sperre (die erst im
            // Abschluss-Completion der Schließen-Animation greift!) muss der
            // SICHTBAR-KEINE-Transition-Fall vorliegen: Solange die Leiste noch
            // einfährt oder gerade ausfährt (`frame.maxX < frame.width`), ist
            // `refreshPagesSidebar`/`update()` die Single Source of Truth — ein
            // zweiter Umlayout-Pass hier war das Restflackern beim Klick.
            guard !isHidden, frame.width > 1, frame.maxX >= frame.width - 0.5 else { return }
            PagesDisplayMode.persisted = displayMode
            // V227 (#0): Menü im neuen Kontext frisch aufbauen (Suche: Normal/Fenster;
            // Seitenleiste: Klein/Groß/Fenster) — sonst bliebe der alte Modus aktiv.
            displayMenuTrigger.menu = buildDisplayMenu()
            applySearchFilter()
            updateModeVisibility()
            setNeedsLayout()
        }
    }

    private enum FilterMode: String {
        case allPages
        case bookmarksOnly

        var title: String {
            switch self {
            case .allPages: return "Alle Seiten"
            case .bookmarksOnly: return "Nur Lesezeichen"
            }
        }
    }

    private static let fixedA5Aspect: CGFloat = 210.0 / 148.0

    private struct PageSummary {
        let id: UUID
        let index: Int
        let revision: UInt64
        let template: PageTemplateDescriptor
        let strokes: [InkStroke]
        let isBookmarked: Bool
        let outlineTitle: String?
        /// V202 (#1b): lazy stub — content not loaded yet (blank white page). Its thumbnail
        /// is never rendered (it would be white and flood the render queue); the sidebar
        /// instead asks the host to load the page content via `onPageContentNeeded`.
        let isUnloaded: Bool
    }

    private struct ThumbCacheKey: Hashable {
        let id: UUID
        let revision: UInt64
        let aspectKey: Int
        let widthBucket: Int
    }

    // Data & Thumbnail Cache
    private var pageSummaries: [PageSummary] = []
    private var unloadedPageIDs: Set<UUID> = []
    private var displayedModelIndices: [Int] = []
    // V216 (G7): echte Dokument-Suche — Suchfeld in der Such-Seitenleiste („der Punkt
    // soll halt nicht leer sein") + Filter über den Seiteninhalt.
    private let searchInputField = UITextField()
    // V225 (#2c): Liquid-Glass-Pill exakt wie die Hauptsuche (Container + Glas + Lupe).
    private let searchGlassPill = UIView()
    private var searchGlassView: UIVisualEffectView?
    private let searchGlassIcon = UIImageView()
    // V218 (#17): „es soll sich deutlich unterscheiden" — die Suche ist EIGENES
    // Listen-Design (Trefferzeilen), nicht das Seiten-Kartenraster + Suchfeld.
    private let searchResultsScroll = ButtonScrollView()
    private let searchHintLabel = UILabel()
    private var searchResultRows: [UIView] = []
    /// V228 (#2): Gruppenüberschriften der Trefferliste („Seite N").
    private var searchHeaderRows: [UIView] = []
    // V227 (#0/#4): „Sortieren nach“ nur in der Suche (Älteste zuerst = Seitenreihenfolge
    // aufsteigend, Neueste = absteigend) + Fußzeile mit Trefferzahl + Pfeilen.
    private let sortButton = GreenSidebarPillButton(title: "Sortieren nach", showsArrow: true)
    private let sortMenuTrigger = UIButton(type: .custom)
    private var searchSortNewestFirst = false
    private let searchFooterView = UIView()
    private let searchFooterDivider = UIView()
    private let searchPrevButton = UIButton(type: .system)
    private let searchNextButton = UIButton(type: .system)
    private let searchCountLabel = UILabel()
    /// V228 (#2): Positionsanzeige „x von y" neben den Pfeilen.
    private let searchPositionLabel = UILabel()
    private let searchLoadingIndicator = UIActivityIndicatorView(style: .medium)
    /// V227 (#4): OCR-Versorgung durch den Host (NotebookView → PageOCRStore).
    var ocrRecordProvider: ((UUID) -> PageOCRRecord?)?
    var ocrAvailableProvider: (() -> Bool)?
    var onSearchBecameActive: (() -> Void)?
    private var ocrPendingCount = 0
    private var ocrRunning = false

    private struct SearchHit {
        let pageIndex: Int
        let pageID: UUID
        let revision: UInt64
        let rect: CGRect // Vision-normalisiert (0...1, unten-links)
        // V232 (#1): Wort-Rechteck NUR um das (erste) gesuchte Wort in der
        // Zeile (proportional aus dem UTF-16-Offset) — Puls auf dem Blatt und
        // Vorschau-Marker markieren nur das Wort, nicht die ganze Zeile.
        let wordRect: CGRect
        // V242 (#1): ALLE Vorkommens-Stellen des Suchbegriffs in dieser Sache
        // (proportional aus jedem Treffer-Bereich) — beim Wählen werden alle
        // Stellen im Sichtbereich pulsierend markiert, nicht nur die erste.
        let wordRects: [CGRect]
        let snippet: String
        // V231 (#2): ALLE Vorkommen des Suchbegriffs in dieser Zeile — ein
        // Treffer-Feld pro Zeile mit mehreren markierten Stellen (statt ein
        // Feld pro Vorkommen). Bereiche in Snippet-Koordinaten.
        let matchRanges: [NSRange]
    }
    private var searchHits: [SearchHit] = []
    private var selectedHitIndex: Int?
    private var searchGeneration = 0
    private var searchDebounce: DispatchWorkItem?
    private var searchScreenshotCache: [String: UIImage] = [:]
    private var searchScreenshotInFlight: Set<String> = []
    private var suppressSearchQueryDidSet = false
    var searchQuery: String = "" {
        didSet { if !suppressSearchQueryDidSet, searchQuery != oldValue { applySearchFilter() } }
    }

    /// V231 (#2): „Beim Öffnen erscheinen Treffer ohne Sucheingabe / der
    /// Suchstand bleibt vom anderen Dokument" — die Suche ist strikt pro
    /// offenem Tab/Dokument getrennt. Jeder Restore (Tab-Wechsel, Dokument-
    /// Öffnen) läuft über diese Funktion: Sie setzt Feld-Text + Query des
    /// ZIEL-Dokuments, invalidiert laufende Suchen des alten Dokuments,
    /// leert Treffer + Auswahl SOFORT (kein stale „48 Treffer" beim Öffnen)
    /// und rechnet dann nur für das neue Dokument neu.
    func restoreSearchState(query: String) {
        searchGeneration &+= 1
        searchDebounce?.cancel()
        searchDebounce = nil
        searchInputField.text = query
        suppressSearchQueryDidSet = true
        searchQuery = query
        suppressSearchQueryDidSet = false
        searchHits = []
        selectedHitIndex = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            renderSearchHits(searching: false)
            refreshSearchFooter()
        } else {
            renderSearchHits(searching: true)
            scheduleSearch()
        }
        setNeedsLayout()
    }
    var onSearchQueryChange: ((String) -> Void)?
    private var unbookmarkedWhileFiltered: Set<UUID> = []
    private var activePageIndex: Int = 0 {
        // V228 (#2): Seitenwechsel → Same-Page-Grau der Trefferliste nachführen.
        didSet {
            if oldValue != activePageIndex { applySearchSamePageGraying() }
        }
    }
    private var filterMode: FilterMode = .allPages
    private var isMultiSelectMode: Bool = false
    private var selectedPageIndices: Set<Int> = []
    private var thumbCache: [ThumbCacheKey: UIImage] = [:]
    private var thumbCacheOrder: [ThumbCacheKey] = []
    private var inFlightKeys: Set<ThumbCacheKey> = []
    // V203 (#1b): THREE render workers. The single serial queue rendered one sidebar
    // thumbnail at a time ("die Seitenleiste lädt Seite für Seite zu langsam") — with
    // hundreds of pages the white stubs below the fold never caught up. Still .utility
    // so the live canvas pipeline keeps priority (V202 #1b), just parallel now.
    private let renderQueues: [DispatchQueue] = [
        DispatchQueue(label: "de.mertastudios.goodnotes.sidebarthumbs.v203a", qos: .utility),
        DispatchQueue(label: "de.mertastudios.goodnotes.sidebarthumbs.v203b", qos: .utility),
        DispatchQueue(label: "de.mertastudios.goodnotes.sidebarthumbs.v203c", qos: .utility),
    ]
    private var renderQueueRR = 0
    private var renderQueue: DispatchQueue {
        renderQueueRR = (renderQueueRR + 1) % renderQueues.count
        return renderQueues[renderQueueRR]
    }
    // V203 (#1b): content loads are batched — one `onPageContentNeeded` call per main-loop
    // turn with ALL missing page indices instead of one call per white card.
    private var pendingContentRequestIndices: Set<Int> = []
    private var contentRequestFlushScheduled = false
    private func requestPageContent(_ index: Int) {
        pendingContentRequestIndices.insert(index)
        guard !contentRequestFlushScheduled else { return }
        contentRequestFlushScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.contentRequestFlushScheduled = false
            let batch = self.pendingContentRequestIndices.sorted()
            self.pendingContentRequestIndices.removeAll()
            if !batch.isEmpty {
                self.onPageContentNeeded?(batch)
            }
        }
    }
    /// V202 (#1b): called with model indices whose content is still unloaded and on screen —
    /// the host loads them so the white stub thumbs can fill in.
    var onPageContentNeeded: (([Int]) -> Void)?

    // Header (Normal Mode)
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let sectionSegmented = UISegmentedControl(items: ["Seiten", "Gliederung"])

    // 3 Equal-Width Green Buttons ("Alle Seiten", "Darstellung", "Auswählen")
    private let controlsRow = UIView()
    private let filterButton = GreenSidebarPillButton(title: "Alle Seiten", showsArrow: true)
    private let displayButton = GreenSidebarPillButton(title: "Darstellung", showsArrow: true)
    /// Transparent menu trigger nested inside `displayButton` so UIKit portals only this
    /// invisible trigger while the visible green pill stays stationary with zero lag.
    private let displayMenuTrigger = UIButton(type: .custom)
    /// V116 (#9): Inside a forced bottom slide-in sheet the presentation cannot be
    /// changed, so "Darstellung" is dimmed & non-interactive.
    private var sidebarControlsLocked = false
    private let selectButton = GreenSidebarPillButton(title: "Auswählen", showsArrow: false)

    // Multi-Select Header & Placeholder Action Bar
    private let selectAllGlassButton = GlassSelectAllPillButton(frame: .zero)
    private let selectDoneButton = GlassCloseButton(frame: .zero)
    private let multiSelectActionsScroll = ButtonScrollView()
    private var multiSelectActionButtons: [MultiSelectPlaceholderActionButton] = []

    private let headerDivider = UIView()
    private let rightDivider = UIView()

    // V110 (#12): Clipped body container enabling left/right slide animations between
    // "Seiten" (`pagesBodyContainer`) and "Gliederung" (`outlineBodyContainer`).
    private let sectionBodyClipContainer = UIView()
    private let pagesBodyContainer = UIView()
    private let outlineBodyContainer = UIView()
    private let outlineScrollView = ButtonScrollView()
    private var outlineRowViews: [OutlineRowView] = []
    private var outlineEntries: [(pageIndex: Int, title: String)] = []
    private let outlineEmptyLabel = UILabel()
    private var lastRenderedSegmentIndex: Int = 0
    private var sectionSlideToken: UInt64 = 0

    // Scrollable Page Grid + Empty/Outline Views
    private let gridScrollView = ButtonScrollView()
    private var cardViews: [SidebarPageCardView] = []
    private let addPageEndTile = SidebarAddPageTileView(frame: .zero)
    private let emptyStateLabel = UILabel()

    // Long-Press Drag-and-Drop State (PenPaletteViewController-style live empty gap)
    private var longPressRecognizer: UILongPressGestureRecognizer!
    /// V230 (#7): Zweiter Finger scrollt während eines Karten-Drags — ein Finger
    /// hält die Karte gedrückt, der andere Finger scrollt die Liste (Seite
    /// schnell an die Zielposition bringen). Nur während des Drags aktiviert.
    private var dragScrollPanRecognizer: UIPanGestureRecognizer!
    private var dragOriginIndex: Int?
    private var dragCurrentIndex: Int?
    private var draggingCard: SidebarPageCardView?
    private var dragGhostView: UIView?
    private var dragTouchOffset: CGPoint = .zero
    private var dragAutoScrollLink: CADisplayLink?
    private var dragLastSelfY: CGFloat = 0
    private var cardFramesCache: [CGRect] = []
    private var pendingCenterPageIndex: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        clipsToBounds = false

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 2, height: 0)

        // Normal Header
        titleLabel.text = "Seiten"
        titleLabel.font = AppTheme.futuraDemi(22)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .left
        addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Seitenleiste schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        // Native Liquid Glass UISegmentedControl matching AddPagePopoverViewController
        sectionSegmented.selectedSegmentIndex = 0
        sectionSegmented.setTitleTextAttributes([
            .font: AppTheme.futuraMedium(13.5),
            .foregroundColor: AppTheme.ink
        ], for: .normal)
        sectionSegmented.setTitleTextAttributes([
            .font: AppTheme.futuraDemi(13.5),
            .foregroundColor: AppTheme.ink
        ], for: .selected)
        sectionSegmented.addTarget(self, action: #selector(sectionSegmentChanged(_:)), for: .valueChanged)
        addSubview(sectionSegmented)

        // 3 Compact Left-Aligned Green Buttons inside pagesBodyContainer so they slide 1:1 with pages
        controlsRow.backgroundColor = .clear
        pagesBodyContainer.addSubview(controlsRow)

        filterButton.showsMenuAsPrimaryAction = true
        filterButton.menu = buildFilterMenu()
        controlsRow.addSubview(filterButton)

        displayButton.showsMenuAsPrimaryAction = false
        displayMenuTrigger.backgroundColor = .clear
        displayMenuTrigger.frame = displayButton.bounds
        displayMenuTrigger.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        displayMenuTrigger.showsMenuAsPrimaryAction = true
        displayMenuTrigger.menu = buildDisplayMenu()
        displayMenuTrigger.accessibilityLabel = "Darstellung"
        displayButton.addSubview(displayMenuTrigger)
        controlsRow.addSubview(displayButton)

        selectButton.addTarget(self, action: #selector(enterMultiSelectTapped), for: .touchUpInside)
        // V216 (G7) / V225 (#2c): „unter der Beschriftung ‚Darstellung‘ eine Eingabe, wie
        // bei der Hauptsuche darunter. Die Eingabe mit dem Liquid-Glass-Stil, wie bei der
        // Hauptsuche. Mach es exakt so. Mehr nicht." — EXAKT die Hauptsuche-Pill:
        // radius 21 continuous, makeAdaptiveGlassEffect, Schatten 0.11/10/(0,3),
        // Glas-Rand 0.65, Blattwerk-Lupe B04LupeSearchGreen 17×17 bei x=13, Feld bei
        // x=36, AppTheme.futuraMedium(14), Placeholder „Suchen", clearButtonMode
        // .whileEditing, Return .search, Autokorrektur aus.
        searchGlassPill.backgroundColor = .clear
        searchGlassPill.layer.cornerRadius = 21
        searchGlassPill.layer.cornerCurve = .continuous
        searchGlassPill.layer.shadowColor = UIColor.black.cgColor
        searchGlassPill.layer.shadowOpacity = 0.11
        searchGlassPill.layer.shadowRadius = 10
        searchGlassPill.layer.shadowOffset = CGSize(width: 0, height: 3)
        let glassView = UIVisualEffectView(effect: makeAdaptiveGlassEffect())
        glassView.layer.cornerRadius = 21
        glassView.layer.cornerCurve = .continuous
        glassView.clipsToBounds = true
        glassView.isUserInteractionEnabled = false
        // V227 (#3): dünner, hellgrauer Rand (wird in `refreshSearchPillTheme`
        // modusabhängig final gesetzt).
        glassView.layer.borderWidth = 0.5
        glassView.layer.borderColor = UIColor(white: 0.78, alpha: 1).cgColor
        searchGlassPill.addSubview(glassView)
        searchGlassView = glassView
        searchGlassIcon.isUserInteractionEnabled = false
        searchGlassPill.addSubview(searchGlassIcon)
        searchInputField.backgroundColor = .clear
        searchInputField.borderStyle = .none
        searchInputField.font = AppTheme.futuraMedium(14)
        searchInputField.clearButtonMode = .whileEditing
        // V218 (#17): eigene Trefferliste + Hinweiszeile (deutlich unterscheidbar).
        searchResultsScroll.backgroundColor = .clear
        searchResultsScroll.alwaysBounceVertical = true
        // V230 (#2): Zeilen sind UIControls (Tap-Ziele) — ohne diese Option
        // verweigert touchesShouldCancel das Scrollen, sobald ein Drag auf
        // einer Zeile beginnt (Liste wirkte bei ~444 Treffern unscrollbar).
        // Ziehen scrollt jetzt überall, Tippen löst weiterhin aus.
        searchResultsScroll.alwaysCancelsControlTracking = true
        searchResultsScroll.isHidden = true
        pagesBodyContainer.addSubview(searchResultsScroll)
        searchHintLabel.font = AppTheme.futuraMedium(12.5)
        searchHintLabel.textColor = .secondaryLabel
        searchHintLabel.textAlignment = .center
        searchHintLabel.numberOfLines = 2
        searchHintLabel.isHidden = true
        pagesBodyContainer.addSubview(searchHintLabel)
        searchInputField.returnKeyType = .search
        searchInputField.autocorrectionType = .no
        searchInputField.addTarget(self, action: #selector(searchFieldChanged(_:)), for: .editingChanged)
        // V226 (#3): „Nach der Fertig-Taste … Tastatur ausblenden."
        searchInputField.addTarget(self, action: #selector(searchFieldDoneTapped), for: .editingDidEndOnExit)
        searchGlassPill.addSubview(searchInputField)
        searchGlassPill.isHidden = true
        pagesBodyContainer.addSubview(searchGlassPill)
        refreshSearchPillTheme()
        controlsRow.addSubview(selectButton)

        // V227 (#4): „Sortieren nach“ (nur Dokument durchsuchen) — Menü Älteste/Neueste.
        sortButton.showsMenuAsPrimaryAction = false
        sortMenuTrigger.backgroundColor = .clear
        sortMenuTrigger.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        sortMenuTrigger.showsMenuAsPrimaryAction = true
        sortMenuTrigger.menu = buildSortMenu()
        sortMenuTrigger.accessibilityLabel = "Sortieren nach"
        sortButton.addSubview(sortMenuTrigger)
        sortButton.isHidden = true
        controlsRow.addSubview(sortButton)

        // V227 (#4): Fußzeile der Suche — Pfeile (erst nach Auswahl aktiv) + Trefferzahl.
        searchFooterView.backgroundColor = .clear
        searchFooterView.isHidden = true
        pagesBodyContainer.addSubview(searchFooterView)
        searchFooterDivider.backgroundColor = AppTheme.border
        searchFooterDivider.isUserInteractionEnabled = false
        searchFooterView.addSubview(searchFooterDivider)
        for (btn, name) in [(searchPrevButton, "chevron.left"), (searchNextButton, "chevron.right")] {
            // V228 (#2): Große grüne Kreis-Pfeile (44 pt) rechts in der Fußzeile.
            btn.setImage(UIImage(systemName: name,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)),
                         for: .normal)
            btn.tintColor = .white
            btn.backgroundColor = AppTheme.penSelection
            btn.layer.cornerRadius = 22
            btn.layer.cornerCurve = .continuous
            btn.clipsToBounds = true
            btn.isEnabled = false
            btn.alpha = 0.35
            searchFooterView.addSubview(btn)
        }
        searchPrevButton.addTarget(self, action: #selector(searchPrevTapped), for: .touchUpInside)
        searchNextButton.addTarget(self, action: #selector(searchNextTapped), for: .touchUpInside)
        // V229 (#2): Schöne Hover-/Klick-Animation — beim Drücken federt der
        // Kreis leicht ein (Scale 0.85), beim Loslassen mit Feder zurück.
        for btn in [searchPrevButton, searchNextButton] {
            btn.addTarget(self, action: #selector(searchArrowTouchDown(_:)), for: .touchDown)
            btn.addTarget(self, action: #selector(searchArrowTouchUp(_:)),
                          for: [.touchUpInside, .touchUpOutside, .touchCancel])
        }
        searchCountLabel.font = AppTheme.futuraMedium(12.5)
        searchCountLabel.textColor = .secondaryLabel
        searchCountLabel.textAlignment = .left
        searchFooterView.addSubview(searchCountLabel)
        // V229 (#2): „x von y" LINKS in der Fußzeile (einzige Trefferanzeige).
        searchPositionLabel.font = AppTheme.futuraMedium(12.5)
        searchPositionLabel.textColor = .secondaryLabel
        searchPositionLabel.textAlignment = .left
        searchFooterView.addSubview(searchPositionLabel)
        searchLoadingIndicator.hidesWhenStopped = true
        searchFooterView.addSubview(searchLoadingIndicator)

        // Multi-Select Header Chrome (hidden initially)
        selectAllGlassButton.isHidden = true
        selectAllGlassButton.addTarget(self, action: #selector(toggleSelectAllTapped), for: .touchUpInside)
        addSubview(selectAllGlassButton)

        selectDoneButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        selectDoneButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        selectDoneButton.accessibilityLabel = "Auswahl beenden"
        selectDoneButton.isHidden = true
        selectDoneButton.addTarget(self, action: #selector(exitMultiSelectTapped), for: .touchUpInside)
        addSubview(selectDoneButton)

        multiSelectActionsScroll.showsHorizontalScrollIndicator = false
        multiSelectActionsScroll.showsVerticalScrollIndicator = false
        multiSelectActionsScroll.alwaysBounceHorizontal = true
        multiSelectActionsScroll.delaysContentTouches = false
        multiSelectActionsScroll.canCancelContentTouches = true
        // V205 (#4): V204-Rücknahme („So wollte ich es aber gar nicht") — der Strip ist
        // wieder SEITLICH SCROLLBAR („Löschen war zu weit rechts"), die Buttons wieder
        // größer wie vorher. Ziehen auf einem Button scrollt wie gewohnt (ButtonScrollView).
        multiSelectActionsScroll.isScrollEnabled = true
        // V206 (#3): das Ziehen BEGINNT sehr oft auf einem Button — der Strip MUSS dann
        // scrollen können („man kann nicht scrollen, wenn man auf einem Button zieht").
        // `MultiSelectPlaceholderActionButton` ist ein UIControl (kein UIButton), und die
        // Standard-Regel in ButtonScrollView cancelt UIControl-Tracking nie → Drag = nie
        // Scroll. alwaysCancelsControlTracking cancelt jeden Button-Press beim Ziehen.
        multiSelectActionsScroll.alwaysCancelsControlTracking = true
        multiSelectActionsScroll.isHidden = true
        addSubview(multiSelectActionsScroll)

        let actionSpecs: [(asset: String, fallback: String, title: String, destructive: Bool)] = [
            ("B01Copy", "doc.on.doc", "Kopieren", false),
            ("G13RotatePageGreen", "rotate.right", "Drehen", false),
            ("B04MoveBookGreen", "folder", "Bewegen", false),
            ("G15ExportPageGreen", "square.and.arrow.up", "Exportieren", false),
            ("G08DeleteRed", "trash", "Löschen", true)
        ]
        for (idx, spec) in actionSpecs.enumerated() {
            let btn = MultiSelectPlaceholderActionButton(
                assetName: spec.asset,
                fallbackSymbol: spec.fallback,
                title: spec.title,
                isDestructive: spec.destructive
            )
            btn.tag = idx
            btn.addTarget(self, action: #selector(placeholderActionTapped(_:)), for: .touchUpInside)
            multiSelectActionsScroll.addSubview(btn)
            multiSelectActionButtons.append(btn)
        }
        updateMultiSelectActionButtonsState()

        headerDivider.backgroundColor = AppTheme.border
        headerDivider.isUserInteractionEnabled = false
        addSubview(headerDivider)

        rightDivider.backgroundColor = AppTheme.border
        rightDivider.isUserInteractionEnabled = false
        addSubview(rightDivider)

        // V110 (#12): Left/right animated section container ("Seiten" <-> "Gliederung")
        sectionBodyClipContainer.backgroundColor = .clear
        sectionBodyClipContainer.clipsToBounds = true
        addSubview(sectionBodyClipContainer)

        pagesBodyContainer.backgroundColor = .clear
        sectionBodyClipContainer.addSubview(pagesBodyContainer)

        outlineBodyContainer.backgroundColor = .clear
        outlineBodyContainer.isHidden = true
        sectionBodyClipContainer.addSubview(outlineBodyContainer)

        outlineEmptyLabel.text = "Keine Gliederung vorhanden."
        outlineEmptyLabel.font = AppTheme.futuraMedium(14)
        outlineEmptyLabel.textColor = AppTheme.muted
        outlineEmptyLabel.textAlignment = .center
        outlineEmptyLabel.numberOfLines = 0
        outlineBodyContainer.addSubview(outlineEmptyLabel)

        outlineScrollView.backgroundColor = .clear
        outlineScrollView.alwaysBounceVertical = true
        outlineScrollView.showsVerticalScrollIndicator = true
        outlineScrollView.delaysContentTouches = false
        outlineScrollView.canCancelContentTouches = true
        outlineScrollView.isHidden = true
        outlineBodyContainer.addSubview(outlineScrollView)

        // Scrollable Grid Container inside `pagesBodyContainer`
        gridScrollView.backgroundColor = .clear
        gridScrollView.alwaysBounceVertical = true
        gridScrollView.showsVerticalScrollIndicator = true
        gridScrollView.delaysContentTouches = true
        gridScrollView.canCancelContentTouches = true
        // V203 (#6): dragging from ANY card control (the selection badges cover the whole
        // card in selection mode) must scroll — taps still fire when the finger does not move.
        gridScrollView.alwaysCancelsControlTracking = true
        gridScrollView.delegate = self
        pagesBodyContainer.addSubview(gridScrollView)

        addPageEndTile.onTap = { [weak self] tile in
            guard let self else { return }
            self.onInteraction?(tile, tile.wasPressedByPencil)
            self.onAddPageFromEndSlot?(tile)
        }
        gridScrollView.addSubview(addPageEndTile)

        emptyStateLabel.font = AppTheme.futuraMedium(14)
        emptyStateLabel.textColor = AppTheme.muted
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.numberOfLines = 0
        emptyStateLabel.isHidden = true
        pagesBodyContainer.addSubview(emptyStateLabel)

        // PenPaletteViewController-style Long-Press Reorder Gesture
        longPressRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressRecognizer.minimumPressDuration = 0.28
        longPressRecognizer.delegate = self
        gridScrollView.addGestureRecognizer(longPressRecognizer)
        // V230 (#7): Scroll-Pan für den zweiten Finger während des Drags.
        dragScrollPanRecognizer = UIPanGestureRecognizer(
            target: self, action: #selector(handleDragScrollPan(_:)))
        dragScrollPanRecognizer.maximumNumberOfTouches = 1
        dragScrollPanRecognizer.delegate = self
        dragScrollPanRecognizer.isEnabled = false
        gridScrollView.addGestureRecognizer(dragScrollPanRecognizer)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.headerDivider.backgroundColor = AppTheme.border
            self.rightDivider.backgroundColor = AppTheme.border
            self.backgroundColor = AppTheme.surface
            self.refreshSearchPillTheme()
        }

        updateModeVisibility()
    }

    /// V225 (#2c): Glas-Effekt EXAKT wie `HomeScreenView.makeAdaptiveGlassEffect()`.
    private func makeAdaptiveGlassEffect() -> UIVisualEffect {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect()
            glass.isInteractive = true
            return glass
        }
        #endif
        return UIBlurEffect(style: traitCollection.userInterfaceStyle == .dark
            ? .systemThinMaterialDark
            : .systemChromeMaterialLight)
    }

    /// V225 (#2c): Text-/Icon-Farben EXAKT wie `HomeScreenView.refreshTheme()` (Suche).
    private func refreshSearchPillTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        // V227 (#3): „Suchleiste soll nur dünnen hellgrauen Rand haben, nicht so stark“ —
        // Haarlinie (0.5 pt) in hellem Grau statt des Standard-Rands der Glas-Schicht.
        searchGlassView?.layer.borderWidth = 0.5
        searchGlassView?.layer.borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.32)
            : UIColor(white: 0.78, alpha: 1)).cgColor
        searchGlassIcon.image = (UIImage(named: "B04LupeSearchGreen", in: .module, compatibleWith: nil)
            ?? UIImage(named: "B04LupeSearchBlack", in: .module, compatibleWith: nil)
            ?? UIImage(named: "B04LupeSearchWhite", in: .module, compatibleWith: nil))?
            .withRenderingMode(.alwaysOriginal)
        searchGlassIcon.alpha = 1.0
        searchInputField.textColor = dark ? UIColor(white: 0.96, alpha: 1.0) : UIColor(white: 0.11, alpha: 1.0)
        searchInputField.tintColor = AppTheme.penSelection
        searchInputField.attributedPlaceholder = NSAttributedString(
            string: "Suchen",
            attributes: [
                .foregroundColor: (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.44 : 0.38),
                .font: AppTheme.futuraMedium(14.0),
            ]
        )
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    // MARK: - Public API

    /// Called every time the sidebar or modal window opens:
    /// - Resets segment back to `"Seiten"` (never persisted!).
    /// - Exits Multi-Select mode cleanly.
    /// - Schedules smooth centering of `mostVisiblePageIndex` inside the scroll view.
    func prepareForOpen(mostVisiblePageIndex: Int) {
        if sectionSegmented.selectedSegmentIndex != 0 {
            sectionSegmented.selectedSegmentIndex = 0
        }
        lastRenderedSegmentIndex = 0
        if isMultiSelectMode {
            isMultiSelectMode = false
            selectedPageIndices.removeAll()
        }
        pagesBodyContainer.transform = .identity
        pagesBodyContainer.alpha = 1
        pagesBodyContainer.isHidden = false
        outlineBodyContainer.transform = .identity
        outlineBodyContainer.alpha = 1
        outlineBodyContainer.isHidden = true
        controlsRow.transform = .identity
        controlsRow.alpha = 1
        filterMode = .allPages
        unbookmarkedWhileFiltered.removeAll()
        filterButton.menu = buildFilterMenu()
        updateFilterButtonTitle()
        displayMenuTrigger.menu = buildDisplayMenu()
        pendingCenterPageIndex = mostVisiblePageIndex
        updateModeVisibility()
        setNeedsLayout()
        // V226 (#2b): KEIN `layoutIfNeeded()`/`centerPageCard` mehr hier — der
        // Centering-Block lief mit STALEN `pageSummaries` VOR dem
        // `refreshPagesSidebar`-Pass von `setSidebarOpen` (Umlayout mit alter
        // Rastergeometrie = Flackern/„Karten springen"). `update()` konsumiert
        // `pendingCenterPageIndex` nach dem Refresh selbst (V222-7d).
    }

    func update(pages: [NotebookPage], revisions: [UInt64], activeIndex: Int,
                unloadedPageIDs: Set<UUID> = [], scrollToActive: Bool = false) {
        let clampedActive = pages.isEmpty ? 0 : max(0, min(pages.count - 1, activeIndex))
        var nextSummaries: [PageSummary] = []
        nextSummaries.reserveCapacity(pages.count)
        for i in pages.indices {
            let rev = revisions.indices.contains(i) ? revisions[i] : 0
            nextSummaries.append(PageSummary(
                id: pages[i].id,
                index: i,
                revision: rev,
                template: pages[i].template,
                strokes: pages[i].strokes,
                isBookmarked: pages[i].isBookmarked,
                outlineTitle: pages[i].outlineTitle,
                isUnloaded: unloadedPageIDs.contains(pages[i].id)))
        }
        self.unloadedPageIDs = unloadedPageIDs
        let oldIDs = cardViews.compactMap { card -> UUID? in
            card.accessibilityIdentifier.flatMap(UUID.init(uuidString:))
        }
        let previousVisibleCount = displayedModelIndices.count
        let shouldAnimateStructure = (window != nil && !isHidden &&
            gridScrollView.bounds.width > 1 &&
            !oldIDs.isEmpty &&
            oldIDs.count == cardViews.count &&
            draggingCard == nil)

        pageSummaries = nextSummaries
        activePageIndex = clampedActive
        selectedPageIndices = selectedPageIndices.filter { $0 >= 0 && $0 < pages.count }
        let nextVisible = computeDisplayedModelIndices()
        let nextIDs = nextVisible.map { pageSummaries[$0].id }
        let structureChanged = (nextVisible != displayedModelIndices) ||
            (cardViews.count != nextVisible.count) ||
            (oldIDs != nextIDs)
        displayedModelIndices = nextVisible
        reloadOutlineEntries()

        if draggingCard == nil {
            if structureChanged {
                if shouldAnimateStructure && previousVisibleCount > 0 {
                    rebuildCardsAnimated(previousIDs: oldIDs, nextIDs: nextIDs)
                } else {
                    rebuildCards()
                }
            } else {
                refreshAllCards()
            }
            updateModeVisibility()
            updateSelectAllButtonTitle()
            // V203 (#1): only a STRUCTURAL change moves frames. Re-laying out on every
            // lazy-load revision bump snapped cards out of their in-flight spring and made
            // the list look cut short ("alle Seiten blieben weiß und plötzlich ist die
            // [Seitenleiste] abgekürzt").
            if structureChanged && !(shouldAnimateStructure && previousVisibleCount > 0) {
                setNeedsLayout()
            }
            if let centerIdx = pendingCenterPageIndex {
                layoutIfNeeded()
                if centerPageCard(at: centerIdx, animated: false) {
                    pendingCenterPageIndex = nil
                }
            } else if scrollToActive {
                layoutIfNeeded()
                centerPageCard(at: clampedActive, animated: false)
            }
        }
        // V201 (#1): keep every thumbnail warm so the sidebar never renders lazily
        // card-by-card when it opens ("kommt hinterher, aber langsam").
        warmAllThumbnails()
    }

    private func computeDisplayedModelIndices() -> [Int] {
        let base: [Int]
        switch filterMode {
        case .allPages:
            base = Array(pageSummaries.indices)
        case .bookmarksOnly:
            base = pageSummaries.indices.filter {
                pageSummaries[$0].isBookmarked || unbookmarkedWhileFiltered.contains(pageSummaries[$0].id)
            }
        }
        // V227 (#4): Die Dokument-Suche filtert NICHT mehr über Textfelder/TextData —
        // gesucht wird ausschließlich im persistierten Vision-OCR-Speicher (siehe
        // `performSearch`). Das Kartenraster bleibt im Such-Modus unangetastet.
        return base
    }

    /// V227 (#4): Suchanfrage — debounced im Hintergrund aus dem OCR-Speicher suchen.
    private func applySearchFilter() {
        if showingSearchPlaceholder {
            scheduleSearch()
        }
        setNeedsLayout()
    }

    private var isSearchOCRUnavailable: Bool {
        ocrAvailableProvider?() == false
    }

    /// OCR-Fortschritt vom Host (NotebookView ← PageOCRStore): Solange Seiten noch
    /// nicht erkannt sind, steht „Wird geladen…"; danach wird die Suche frisch
    /// gerechnet (Treffer aus neu erkannten Seiten kommen hinzu).
    func setOCRProgress(pending: Int, running: Bool) {
        let wasBusy = ocrPendingCount > 0 || ocrRunning
        ocrPendingCount = pending
        ocrRunning = running
        let isBusy = pending > 0 || running
        refreshSearchFooter()
        if wasBusy && !isBusy, showingSearchPlaceholder,
           !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleSearch()
        }
    }

    private func scheduleSearch() {
        searchGeneration &+= 1
        let generation = searchGeneration
        searchDebounce?.cancel()
        refreshSearchFooter(searching: true)
        let work = DispatchWorkItem { [weak self] in
            self?.performSearch(generation: generation)
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Eigentliche Suche — komplett im Hintergrund über dem OCR-Speicher.
    /// Liefert Treffer inkl. Snippet-Ausschnitt + normierter Treffer-Box.
    private func performSearch(generation: Int) {
        guard showingSearchPlaceholder else { return }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchHits = []
            selectedHitIndex = nil
            renderSearchHits(searching: false)
            return
        }
        let summaries = pageSummaries.map { (id: $0.id, index: $0.index, revision: $0.revision) }
        let provider = ocrRecordProvider
        let newestFirst = searchSortNewestFirst
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var hits: [SearchHit] = []
            let ordered = newestFirst ? summaries.reversed() : summaries
            for summary in ordered {
                guard let record = provider?(summary.id) else { continue }
                for line in record.lines {
                    // V231 (#2): ALLE Vorkommen in der Zeile sammeln — EIN
                    // Treffer-Feld pro Zeile mit mehreren markierten Stellen
                    // (vorher wurde jedes Vorkommen ein eigenes Feld).
                    var lineRanges: [NSRange] = []
                    var searchStart = line.text.startIndex
                    while let range = line.text.range(of: q, options: [.caseInsensitive],
                                                       range: searchStart..<line.text.endIndex) {
                        lineRanges.append(NSRange(range, in: line.text))
                        searchStart = range.upperBound
                    }
                    guard let first = lineRanges.first, let last = lineRanges.last else { continue }
                    // Snippet: Zeile um ALLE Treffer herum (Fenster mit Ellipsen).
                    var snippet = line.text
                    var snippetRanges = lineRanges
                    if line.text.count > 90 {
                        let lo = max(0, first.location - 32)
                        let hi = min(line.text.count, last.location + last.length + 42)
                        let loIdx = line.text.index(line.text.startIndex, offsetBy: lo)
                        let hiIdx = line.text.index(line.text.startIndex, offsetBy: hi)
                        snippet = String(line.text[loIdx..<hiIdx])
                        snippetRanges = lineRanges.map { NSRange(location: $0.location - lo + (lo > 0 ? 1 : 0), length: $0.length) }
                        if lo > 0 { snippet = "…" + snippet }
                        if hi < line.text.count { snippet += "…" }
                    }
                    // V232 (#1): Wort-Rechteck proportional aus dem UTF-16-
                    // Offset des ersten Treffers in der Zeile (die OCR-Zeile
                    // speichert nur die Gesamt-Box; Anteile über die
                    // UTF-16-Länge abbilden).
                    let lineLen = max(1, (line.text as NSString).length)
                    let wordRect = CGRect(
                        x: line.bounds.minX + line.bounds.width * CGFloat(first.location) / CGFloat(lineLen),
                        y: line.bounds.minY,
                        width: max(0.008, line.bounds.width * CGFloat(first.length) / CGFloat(lineLen)),
                        height: line.bounds.height)
                    // V242 (#1): Jede Vorkommens-Stelle einzeln als Wort-Rechteck
                    // (gleiche proportionale Abbildung wie bei `wordRect`).
                    let wordRects = lineRanges.map { range in
                        CGRect(
                            x: line.bounds.minX + line.bounds.width * CGFloat(range.location) / CGFloat(lineLen),
                            y: line.bounds.minY,
                            width: max(0.008, line.bounds.width * CGFloat(range.length) / CGFloat(lineLen)),
                            height: line.bounds.height)
                    }
                    hits.append(SearchHit(pageIndex: summary.index, pageID: summary.id,
                                          revision: summary.revision, rect: line.bounds,
                                          wordRect: wordRect, wordRects: wordRects,
                                          snippet: snippet, matchRanges: snippetRanges))
                }
            }
            DispatchQueue.main.async {
                guard let self, self.searchGeneration == generation else { return }
                // V229 (#2/P5): Innerhalb jeder Seite nach Lage sortieren
                // (oben→unten, dann links→rechts). Vision-Y läuft unten→oben,
                // daher absteigend nach midY — in Zeilen-Bändern, damit
                // Treffer derselben Zeile links vor rechts stehen. STRENG
                // lexikographisch über diskrete Schlüssel (Band als Int,
                // danach exakte Vergleiche) — die V228-0.001-Schwelle war
                // nicht transitiv (a≈b, b≈c, a≉c) und kann Swift's Sort
                // zum Absturz bringen. Kein 500er-Deckel mehr: die Anzeige
                // („x von y") muss exakt sein, nie gerundet/abgeschnitten.
                let sorted = hits.sorted { a, b in
                    if a.pageIndex != b.pageIndex {
                        return newestFirst ? a.pageIndex > b.pageIndex : a.pageIndex < b.pageIndex
                    }
                    let bandA = Int((a.rect.midY * 40).rounded())
                    let bandB = Int((b.rect.midY * 40).rounded())
                    if bandA != bandB { return bandA > bandB }
                    if a.rect.minX != b.rect.minX { return a.rect.minX < b.rect.minX }
                    if a.rect.minY != b.rect.minY { return a.rect.minY > b.rect.minY }
                    if a.rect.maxX != b.rect.maxX { return a.rect.maxX < b.rect.maxX }
                    return a.rect.maxY > b.rect.maxY
                }
                self.searchHits = sorted
                self.selectedHitIndex = nil
                self.renderSearchHits(searching: false)
            }
        }
    }

    /// Fußzeile: NUR Positionsanzeige „x von y" (+ Pfeile). Die doppelte
    /// Trefferzahl („38 Treffer gefunden") ist entfernt — sie wurde
    /// abgeschnitten und wiederholt nur, was „x von y" schon sagt.
    /// Während der Suche steht „Wird durchsucht (x %)" MITTIG über der
    /// Ergebnisliste (searchHintLabel), nicht in der Fußzeile.
    private func refreshSearchFooter(searching: Bool = false) {
        let footerVisible = showingSearchPlaceholder && !isSearchOCRUnavailable
        searchFooterView.isHidden = !footerVisible
        let ocrBusy = ocrPendingCount > 0 || ocrRunning
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let busy = searching || ocrBusy
        if busy {
            searchLoadingIndicator.startAnimating()
            if !q.isEmpty {
                searchHintLabel.isHidden = false
                if ocrBusy {
                    let total = pageSummaries.count
                    if total > 0 {
                        let done = max(0, min(total, total - ocrPendingCount))
                        let pct = Int((Double(done) / Double(total) * 100).rounded())
                        searchHintLabel.text = "Wird durchsucht (\(pct) %)"
                    } else {
                        searchHintLabel.text = "Wird durchsucht…"
                    }
                } else {
                    searchHintLabel.text = "Wird durchsucht…"
                }
            }
        } else {
            searchLoadingIndicator.stopAnimating()
            // Fertig: Hint nur zeigen, wenn es wirklich nichts zu zeigen gibt
            // (keine Treffer) — sonst verdeckt er die Liste.
            if !q.isEmpty, searchHits.isEmpty, !isSearchOCRUnavailable {
                searchHintLabel.isHidden = false
                searchHintLabel.text = "Keine Treffer"
            } else if !searching {
                searchHintLabel.isHidden = true
            }
        }
        searchCountLabel.text = ""
        updateSearchArrowStates()
        setNeedsLayout()
    }

    private func updateSearchArrowStates() {
        let hasHits = !searchHits.isEmpty
        let selected = selectedHitIndex.flatMap { searchHits.indices.contains($0) ? $0 : nil }
        // V228 (#2): „Nächster Treffer" funktioniert auch ohne Vorauswahl —
        // der nächste Pfeil springt dann auf den ersten (zurück: letzten) Treffer.
        searchPrevButton.isEnabled = hasHits && (selected.map { $0 > 0 } ?? true)
        searchNextButton.isEnabled = hasHits && (selected.map { $0 < searchHits.count - 1 } ?? true)
        searchPrevButton.alpha = searchPrevButton.isEnabled ? 1 : 0.35
        searchNextButton.alpha = searchNextButton.isEnabled ? 1 : 0.35
        // V228 (#2): Positionsanzeige „x von y".
        // V230 (#2): „Ganz unten: wenn noch kein Suchergebnis ausgewählt ist,
        // einfach Gesamtanzahl anzeigen, z. B. ‚5 Suchergebnisse‘, statt ‚x von y‘."
        if let selected {
            searchPositionLabel.text = "\(selected + 1) von \(searchHits.count)"
        } else if searchHits.count == 1 {
            searchPositionLabel.text = "1 Suchergebnis"
        } else if !searchHits.isEmpty {
            searchPositionLabel.text = "\(searchHits.count) Suchergebnisse"
        } else {
            searchPositionLabel.text = ""
        }
    }

    /// V227 (#4): Trefferfelder OHNE Hintergrund, getrennt durch Haarlinien.
    /// Großer Titel „Seite N", darunter das Text-Snippet (Treffer grün markiert),
    /// rechts ein quadratischer Seiten-Screenshot (etwas herausgezoomt, Treffer grün).
    private func renderSearchHits(searching: Bool) {
        for v in searchResultRows { v.removeFromSuperview() }
        searchResultRows.removeAll()
        for v in searchHeaderRows { v.removeFromSuperview() }
        searchHeaderRows.removeAll()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSearchOCRUnavailable {
            // V227 (#4): Vision auf diesem Gerät nicht verfügbar — Hinweistext
            // mittig-unten in der Such-Seitenleiste.
            searchHintLabel.text = "Das Modell zur Bilderkennung ist auf diesem Gerät leider nicht verfügbar."
            searchHintLabel.isHidden = false
            searchResultsScroll.contentSize = .zero
            refreshSearchFooter()
            return
        }
        guard !q.isEmpty else {
            searchHintLabel.text = "Gib oben einen Suchbegriff ein."
            searchHintLabel.isHidden = false
            searchResultsScroll.contentSize = .zero
            refreshSearchFooter(searching: searching)
            return
        }
        guard !searchHits.isEmpty else {
            searchHintLabel.text = "Keine Treffer für „\(q)“."
            searchHintLabel.isHidden = !searching
            searchResultsScroll.contentSize = .zero
            refreshSearchFooter(searching: searching)
            return
        }
        searchHintLabel.isHidden = searching
        // V229 (#2): Gruppenüberschriften je Seite — großer Titel ZWISCHEN
        // zwei Linien, kein Feld/Hintergrund. Treffer innerhalb der Gruppe
        // nach Lage sortiert (Sortierung in `performSearch`). Zeilen zeigen
        // nur Snippet + Screenshot. Die Positionen setzt ausschließlich
        // `layoutSearchRows` (Render + Layout teilen sich EIN System — die
        // V228-Doppelberechnung mit i*88 machte die Liste ab ~444 Zeilen
        // unerreichbar, weil Frames über die contentSize hinausliefen).
        let rowH: CGFloat = 76
        var pageCounts: [Int: Int] = [:]
        for hit in searchHits { pageCounts[hit.pageIndex, default: 0] += 1 }
        var lastPage: Int?
        for (i, hit) in searchHits.enumerated() {
            if hit.pageIndex != lastPage {
                lastPage = hit.pageIndex
                let header = UIView()
                header.isUserInteractionEnabled = false
                // V229 (#2): obere + untere Linie über die volle Listenbreite.
                for lineTag in [994, 995] {
                    let line = UIView()
                    line.tag = lineTag
                    line.backgroundColor = AppTheme.border
                    line.isUserInteractionEnabled = false
                    header.addSubview(line)
                }
                // V230 (#2): KEIN grüner Punkt mehr auf der aktiven Seite
                // („Seite soll keinen grünen Punkt haben, wenn man darauf
                // ist") — der Punkt (tag 996) ist entfernt. Titel links groß,
                // Trefferanzahl rechts (tag 992).
                let headLabel = UILabel()
                headLabel.tag = 993
                // V231 (#2): „Seiten-Titel mit Seitenzahl ruhig etwas größer".
                headLabel.font = AppTheme.futuraDemi(22)
                headLabel.textColor = AppTheme.ink
                headLabel.text = "Seite \(hit.pageIndex + 1)"
                header.addSubview(headLabel)
                let countLabel = UILabel()
                countLabel.tag = 992
                countLabel.font = AppTheme.futuraMedium(14)
                countLabel.textColor = .secondaryLabel
                countLabel.textAlignment = .right
                let hitCount = pageCounts[hit.pageIndex] ?? 0
                countLabel.text = hitCount == 1 ? "1 Treffer" : "\(hitCount) Treffer"
                header.addSubview(countLabel)
                header.accessibilityIdentifier = "page-\(hit.pageIndex)"
                searchResultsScroll.addSubview(header)
                searchHeaderRows.append(header)
            }
            let row = UIControl()
            row.tag = i
            row.backgroundColor = .clear
            row.addTarget(self, action: #selector(searchRowTapped(_:)), for: .touchUpInside)

            let snippet = UILabel()
            snippet.tag = 997
            snippet.numberOfLines = 3
            snippet.font = AppTheme.futuraMedium(13.5)
            snippet.textColor = .secondaryLabel
            snippet.isUserInteractionEnabled = false
            let attr = NSMutableAttributedString(string: hit.snippet, attributes: [
                .font: AppTheme.futuraMedium(13.5),
                .foregroundColor: UIColor.secondaryLabel
            ])
            // V231 (#2): ALLE Vorkommen dieser Zeile grün markieren (ein Feld,
            // mehrere markierte Stellen).
            let snippetLen = (hit.snippet as NSString).length
            for range in hit.matchRanges
            where range.location != NSNotFound
               && range.location + range.length <= snippetLen {
                // V230 (#2): Treffer GRÜN markieren statt gelb — halbtransparenter
                // grüner Marker-Hintergrund, der Text selbst bleibt dunkel und
                // voll lesbar (scheint durch den Marker hindurch).
                attr.addAttribute(.foregroundColor, value: AppTheme.ink,
                                  range: range)
                attr.addAttribute(.backgroundColor,
                                  value: AppTheme.penSelection.withAlphaComponent(0.38),
                                  range: range)
            }
            snippet.attributedText = attr
            row.addSubview(snippet)

            let shot = UIImageView()
            shot.tag = 998
            shot.contentMode = .scaleAspectFill
            shot.clipsToBounds = true
            shot.layer.cornerRadius = 8
            shot.layer.cornerCurve = .continuous
            shot.layer.borderWidth = 0.6
            shot.layer.borderColor = AppTheme.border.cgColor
            shot.backgroundColor = UIColor.secondarySystemFill.withAlphaComponent(0.4)
            shot.isUserInteractionEnabled = false
            row.addSubview(shot)

            // V228 (#2): Trenner nur zwischen Treffern derselben Seite.
            if i + 1 < searchHits.count, searchHits[i + 1].pageIndex == hit.pageIndex {
                let sep = UIView()
                sep.tag = 999
                sep.backgroundColor = AppTheme.border
                sep.isUserInteractionEnabled = false
                row.addSubview(sep)
            }
            layoutSearchRow(row, at: i)
            searchResultsScroll.addSubview(row)
            searchResultRows.append(row)
            loadSearchScreenshot(for: hit, into: shot)
        }
        // V229 (#2): EIN Layout-System für Header + Zeilen + contentSize.
        layoutSearchRows(width: max(80, bounds.width))
        applySearchSamePageGraying()
        refreshSearchFooter(searching: searching)
    }

    /// V229 (#2): Positioniert Gruppenüberschriften (34 pt: Linie – Titel –
    /// Linie, KEIN Feld) und Trefferzeilen (76 pt) exakt aufeinanderfolgend
    /// und setzt die contentSize auf die echte Listenhöhe — ALLE Treffer
    /// sind bis zum Ende scrollbar (kein Runden, keine abgeschnittenen
    /// Zeilen). Wird von `renderSearchHits` UND `layoutSubviews` gerufen,
    /// damit Breitenänderungen dieselbe Geometrie erzeugen.
    private func layoutSearchRows(width: CGFloat) {
        // V230 (#2): Felder deutlich größer (Kopf 34→48, Zeilen 76→118),
        // Titel und Trefferanzahl entsprechend größer.
        let headerH: CGFloat = 48
        let rowH: CGFloat = 118
        let pad: CGFloat = 16
        var y: CGFloat = 4
        var headerIdx = 0
        var lastPage: Int?
        for (i, hit) in searchHits.enumerated() {
            if hit.pageIndex != lastPage {
                lastPage = hit.pageIndex
                if headerIdx < searchHeaderRows.count {
                    let header = searchHeaderRows[headerIdx]
                    header.frame = CGRect(x: 0, y: y, width: width, height: headerH)
                    for sub in header.subviews {
                        switch sub.tag {
                        case 994: // obere Linie
                            sub.frame = CGRect(x: pad, y: 0, width: max(40, width - pad * 2), height: 0.6)
                        case 995: // untere Linie
                            sub.frame = CGRect(x: pad, y: headerH - 0.6, width: max(40, width - pad * 2), height: 0.6)
                        case 992: // Trefferanzahl rechts
                            sub.frame = CGRect(x: width - pad - 120, y: (headerH - 22) / 2,
                                               width: 120, height: 22)
                        case 993: // Titel links (V230: ohne Punkt davor)
                            sub.frame = CGRect(x: pad, y: (headerH - 30) / 2,
                                               width: max(60, width - pad * 2 - 130), height: 30)
                        default:
                            break
                        }
                    }
                }
                headerIdx += 1
                y += headerH
            }
            if i < searchResultRows.count {
                let row = searchResultRows[i]
                row.frame = CGRect(x: 0, y: y, width: width, height: rowH)
                layoutSearchRow(row, at: i)
            }
            y += rowH
        }
        searchResultsScroll.contentSize = CGSize(width: width, height: searchHits.isEmpty ? 1 : y + 8)
    }

    /// V229 (#2): KEIN Ausgrauen — alle Zeilen bleiben voll sichtbar und
    /// anklickbar. V230 (#2): auch kein grüner Punkt mehr auf der aktiven
    /// Seite („Seite soll keinen grünen Punkt haben, wenn man darauf ist")
    /// — die Kopf-Auswahl lebt allein in `layoutSearchRows` (Titel links,
    /// Trefferanzahl rechts). Diese Funktion stellt nur noch die volle
    /// Deckkraft aller Zeilen-Elemente sicher.
    private func applySearchSamePageGraying() {
        guard showingSearchPlaceholder, !searchHits.isEmpty else { return }
        for row in searchResultRows {
            for sub in row.subviews where sub.tag == 997 || sub.tag == 998 {
                sub.alpha = 1
            }
        }
    }

    private func layoutSearchRow(_ row: UIView, at index: Int) {
        guard searchHits.indices.contains(index) else { return }
        _ = index
        let w = row.bounds.width
        let pad: CGFloat = 16
        let shotSide: CGFloat = 88
        let textW = max(60, w - pad * 2 - shotSide - 12)
        for sub in row.subviews {
            switch sub.tag {
            case 997: // Snippet
                sub.frame = CGRect(x: pad, y: 12, width: textW, height: row.bounds.height - 24)
            case 998: // Screenshot
                sub.frame = CGRect(x: w - pad - shotSide,
                                   y: (row.bounds.height - shotSide) / 2,
                                   width: shotSide, height: shotSide)
            case 999: // Trenner
                sub.frame = CGRect(x: pad, y: row.bounds.height - 0.6,
                                   width: max(40, w - pad * 2), height: 0.6)
            default:
                break
            }
        }
    }

    /// Quadratischer, etwas herausgezoomter Seiten-Ausschnitt um den Treffer,
    /// mit grün hervorgehobener Treffer-Box — im Hintergrund gerendert + gecacht.
    private func loadSearchScreenshot(for hit: SearchHit, into imageView: UIImageView) {
        // V232 (#1): Schlüssel über das WORT-Rechteck (wechselt mit der Suche,
        // sonst käme das alte Zeilenbild mit falscher Box aus dem Cache).
        let key = "\(hit.pageID.uuidString)-\(hit.revision)-w\(hit.wordRect.minX)-\(hit.wordRect.minY)-\(hit.wordRect.width)-\(hit.wordRect.height)"
        imageView.accessibilityIdentifier = key
        if let cached = searchScreenshotCache[key] {
            imageView.image = cached
            return
        }
        guard !searchScreenshotInFlight.contains(key),
              let summary = pageSummaries.first(where: { $0.id == hit.pageID }) else { return }
        searchScreenshotInFlight.insert(key)
        let strokes = summary.strokes
        let template = summary.template
        // V232 (#1): Ausschnitt + Marker um das WORT — vorher war die Box das
        // ganze Zeilen-Rechteck (breiter als der quadratische Crop → grüne
        // Vollfläche, „man sieht dadurch nichts").
        let hitRect = hit.wordRect
        // V230 (#2): höhere Render-Auflösung, damit der stärker gezoomte
        // Ausschnitt scharf bleibt (vorher 360 px → weicher Matsch).
        let renderSide: CGFloat = 640
        renderQueue.async { [weak self] in
            let pageImage = PassivePageRenderer.render(
                strokes: strokes, template: template,
                pixelSize: CGSize(width: renderSide, height: renderSide * max(0.2, template.aspectRatio)))
            var result: UIImage?
            if let pageImage {
                // Treffer-Mitte in Bildkoordinaten (Vision-Y ist unten→oben).
                let cx = hitRect.midX
                let cyTop = 1 - hitRect.midY
                // V230 (#2): QUADRATISCHER Pixel-Crop statt Rechteck — der alte
                // Crop (0.30·Breite × 0.30·Höhe) war bei Hochformat-Seiten ein
                // hohes Rechteck, das in die quadratische Ausgabe geclippt wurde
                // und die grüne Box gegen den sichtbaren Ausschnitt verrutschen
                // ließ. Jetzt: quadratischer Ausschnitt in Pixeln, stärker
                // gezoomt (0.24 statt 0.30 Breitenanteil), Box exakt über dieselbe
                // Abbildung gerechnet — was hinter der Markierung steht, ist
                // sichtbar (Marker nur noch 0.28 deckend statt 0.42).
                let pw = pageImage.size.width
                let ph = pageImage.size.height
                let sideFrac: CGFloat = 0.24
                let cropSide = pw * sideFrac
                var originX = cx * pw - cropSide / 2
                var originY = cyTop * ph - cropSide / 2
                originX = max(0, min(max(0, pw - cropSide), originX))
                originY = max(0, min(max(0, ph - cropSide), originY))
                let outSide: CGFloat = 272
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                result = UIGraphicsImageRenderer(size: CGSize(width: outSide, height: outSide),
                                                 format: format).image { ctx in
                    // Ausschnitt: auf die Ausgabegröße clippen und das Bild um
                    // den Crop-Ursprung versetzen (kein draw(at:from:) in UIKit-Swift).
                    // Der quadratische Crop wird 1:1 auf die Ausgabe skaliert.
                    ctx.cgContext.saveGState()
                    ctx.cgContext.clip(to: CGRect(x: 0, y: 0, width: outSide, height: outSide))
                    let s = outSide / cropSide
                    // Reihenfolge: scaleBy ZUERST (äußerste Transformation),
                    // dann translate — ergibt exakt s·(p − origin) wie die Box.
                    ctx.cgContext.scaleBy(x: s, y: s)
                    ctx.cgContext.translateBy(x: -originX, y: -originY)
                    pageImage.draw(at: .zero)
                    ctx.cgContext.restoreGState()
                    // Treffer-Grün: Box exakt in denselben Ausschnitt abbilden
                    // (Vision-Y gespiegelt: (1 − maxY) ist die Oberkante).
                    let hx = (hitRect.minX * pw - originX) / cropSide * outSide
                    let hw = max(6, hitRect.width * pw / cropSide * outSide)
                    let hy = ((1 - hitRect.maxY) * ph - originY) / cropSide * outSide
                    let hh = max(6, hitRect.height * ph / cropSide * outSide)
                    let box = CGRect(x: hx, y: hy, width: hw, height: hh)
                    AppTheme.penSelection.withAlphaComponent(0.28).setFill()
                    UIRectFill(box)
                    AppTheme.penSelection.setStroke()
                    let path = UIBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), cornerRadius: 3)
                    path.lineWidth = 3
                    path.stroke()
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.searchScreenshotInFlight.remove(key)
                guard let result else { return }
                self.searchScreenshotCache[key] = result
                if self.searchScreenshotCache.count > 120 {
                    let firstKey = self.searchScreenshotCache.keys.first
                    if let firstKey { self.searchScreenshotCache.removeValue(forKey: firstKey) }
                }
                if imageView.accessibilityIdentifier == key {
                    imageView.image = result
                }
                // V228 (#2): Auch während des Renders neu gebaute Zeilen mit
                // gleichem Schlüssel füllen — sonst bleibt deren Screenshot
                // grau, weil der In-Flight-Schlüssel als „läuft schon" galt
                // und das Ergebnis nur an der alten (längst entfernten) Zeile landete.
                for row in self.searchResultRows {
                    for sub in row.subviews where sub.tag == 998 {
                        if sub.accessibilityIdentifier == key {
                            (sub as? UIImageView)?.image = result
                        }
                    }
                }
            }
        }
    }

    @objc private func searchRowTapped(_ sender: UIControl) {
        selectSearchHit(at: sender.tag)
    }

    /// V229 (#2): Pfeil-Kreise federn beim Drücken ein und beim Loslassen
    /// mit kurzer Feder zurück — ruhige, wertige Rückmeldung.
    @objc private func searchArrowTouchDown(_ sender: UIButton) {
        UIView.animate(withDuration: 0.14, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            sender.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        }
    }

    @objc private func searchArrowTouchUp(_ sender: UIButton) {
        UIView.animate(withDuration: 0.38, delay: 0,
                       usingSpringWithDamping: 0.55, initialSpringVelocity: 0.6,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            sender.transform = .identity
        }
    }

    @objc private func searchPrevTapped() {
        guard !searchHits.isEmpty else { return }
        // V228 (#2): Ohne Vorauswahl springt „Vorheriger" auf den letzten Treffer.
        if let selected = selectedHitIndex, searchHits.indices.contains(selected) {
            guard selected > 0 else { return }
            selectSearchHit(at: selected - 1)
        } else {
            selectSearchHit(at: searchHits.count - 1)
        }
    }

    @objc private func searchNextTapped() {
        guard !searchHits.isEmpty else { return }
        // V228 (#2): Ohne Vorauswahl springt „Nächster Treffer" auf den ersten.
        if let selected = selectedHitIndex, searchHits.indices.contains(selected) {
            guard selected < searchHits.count - 1 else { return }
            selectSearchHit(at: selected + 1)
        } else {
            selectSearchHit(at: 0)
        }
    }

    /// V232 (#1): Beim erneuten Öffnen der Suche ist die frühere Zeilen-Auswahl
    /// (grau hinterlegt) weg — „hat man es dann nicht mehr". Der Puls auf dem
    /// Blatt bleibt davon unberührt (NotebookView suspendiert/zeigt ihn).
    func deselectSearchHit() {
        selectedHitIndex = nil
        for row in searchResultRows { row.backgroundColor = .clear }
        updateSearchArrowStates()
        refreshSearchFooter()
    }

    /// Auswahl: Feld bleibt grau (man steht auf dessen Seite), Pfeile werden aktiv,
    /// die Seite wird angesprungen.
    private func selectSearchHit(at index: Int) {
        guard searchHits.indices.contains(index) else { return }
        selectedHitIndex = index
        for (i, row) in searchResultRows.enumerated() {
            row.backgroundColor = (i == index)
                ? UIColor.systemGray.withAlphaComponent(0.16) : .clear
        }
        applySearchSamePageGraying()
        updateSearchArrowStates()
        let hit = searchHits[index]
        if searchResultRows.indices.contains(index) {
            // V228 (#2): Ausgewählte Zeile MITTIG in der Ergebnisliste zeigen
            // (statt oben anzulegen).
            let row = searchResultRows[index]
            let viewportH = searchResultsScroll.bounds.height
            let maxY = max(0, searchResultsScroll.contentSize.height - viewportH)
            let targetY = min(maxY, max(0, row.frame.midY - viewportH * 0.5))
            if abs(searchResultsScroll.contentOffset.y - targetY) > 2 {
                searchResultsScroll.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
            }
        }
        // V228 (#2): Seite wechseln, Treffer auf der Zeichenfläche mittig
        // zeigen und pulsieren lassen (NotebookView.focusSearchHit).
        // V232 (#1): Nur das Wort pulsiert, nicht die ganze Zeile.
        if let onSelectSearchHit {
            onSelectSearchHit(hit.pageIndex, hit.wordRects.isEmpty ? [hit.wordRect] : hit.wordRects)
        } else {
            onSelectPage?(hit.pageIndex)
        }
    }

    private func buildSortMenu() -> UIMenu {
        let oldest = UIAction(title: "Älteste", state: searchSortNewestFirst ? .off : .on) { [weak self] _ in
            guard let self, self.searchSortNewestFirst else { return }
            self.searchSortNewestFirst = false
            self.sortMenuTrigger.menu = self.buildSortMenu()
            self.scheduleSearch()
        }
        let newest = UIAction(title: "Neueste", state: searchSortNewestFirst ? .on : .off) { [weak self] _ in
            guard let self, !self.searchSortNewestFirst else { return }
            self.searchSortNewestFirst = true
            self.sortMenuTrigger.menu = self.buildSortMenu()
            self.scheduleSearch()
        }
        return UIMenu(children: [oldest, newest])
    }

    /// V226 (#3): „Fertig"-Taste → Tastatur ausblenden.
    @objc private func searchFieldDoneTapped() {
        searchInputField.resignFirstResponder()
    }

    @objc private func searchFieldChanged(_ sender: UITextField) {
        searchQuery = sender.text ?? ""
        onSearchQueryChange?(searchQuery)
        // V227 (#4): Echtzeit-Suche aus dem OCR-Speicher (debounced, Hintergrund).
        if showingSearchPlaceholder { scheduleSearch() }
    }

    /// V201 (#1): eagerly render + cache EVERY page thumbnail in the background
    /// ("Die Seitenleiste kommt hinterher, aber langsam"). Cache hits are a dictionary
    /// lookup, so this is safe to run after every refresh; uncached pages render
    /// sequentially on the dedicated thumb queue and land in `thumbCache`.
    func warmAllThumbnails() {
        for summary in pageSummaries where !summary.isUnloaded {
            loadThumbnail(for: summary, into: nil)
        }
    }

    func invalidateAllThumbnails() {
        thumbCache.removeAll()
        thumbCacheOrder.removeAll()
        inFlightKeys.removeAll()
        refreshAllCards()
    }

    @discardableResult
    func centerPageCard(at index: Int, animated: Bool) -> Bool {
        guard let slot = displayedModelIndices.firstIndex(of: index),
              cardViews.indices.contains(slot),
              cardFramesCache.indices.contains(slot),
              gridScrollView.bounds.height > 1 else { return false }
        let frame = cardFramesCache[slot]
        let viewH = gridScrollView.bounds.height
        let contentH = gridScrollView.contentSize.height
        let maxOffsetY = max(0, contentH - viewH)
        let targetY = min(maxOffsetY, max(0, frame.midY - viewH * 0.5))
        gridScrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: animated)
        loadVisibleThumbnails()
        return true
    }

    // MARK: - Menus & Mode State

    private func updatePresentationChrome() {
        rightDivider.isHidden = isSheetPresentation || isWindowPresentation
        layer.shadowOpacity = (isSheetPresentation || isWindowPresentation) ? 0 : 0.08
    }

    private func updateFilterButtonTitle() {
        filterButton.setTitleText(filterMode.title)
        setNeedsLayout()
    }

    private func buildFilterMenu() -> UIMenu {
        let allAction = UIAction(
            title: FilterMode.allPages.title,
            state: filterMode == .allPages ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.filterMode = .allPages
            self.unbookmarkedWhileFiltered.removeAll()
            self.updateFilterButtonTitle()
            self.filterButton.menu = self.buildFilterMenu()
            self.applyFilterChange()
        }
        let bookmarkAction = UIAction(
            title: FilterMode.bookmarksOnly.title,
            state: filterMode == .bookmarksOnly ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.filterMode = .bookmarksOnly
            self.unbookmarkedWhileFiltered.removeAll()
            self.updateFilterButtonTitle()
            self.filterButton.menu = self.buildFilterMenu()
            self.applyFilterChange()
        }
        return UIMenu(children: [allAction, bookmarkAction])
    }

    private func applyFilterChange() {
        displayedModelIndices = computeDisplayedModelIndices()
        rebuildCards()
        updateModeVisibility()
        updateSelectAllButtonTitle()
        setNeedsLayout()
        layoutIfNeeded()
        if displayedModelIndices.contains(activePageIndex) {
            centerPageCard(at: activePageIndex, animated: true)
        } else if gridScrollView.contentOffset.y > 0 {
            gridScrollView.setContentOffset(.zero, animated: true)
        }
        loadVisibleThumbnails()
    }

    private func buildDisplayMenu() -> UIMenu {
        // V227 (#0): „die Auswahl Normal/Fenster soll es NUR bei Dokument durchsuchen
        // geben. Mach bei der Seitenleiste wieder die Optionen Klein, Groß und
        // Fenster.“ — Normal-Seitenleiste: Klein/Groß/Fenster; Such-Leiste weiterhin
        // nur Normal (= .large-Raster) und Fenster.
        let actions: [PagesDisplayMode] = showingSearchPlaceholder ? [.large, .window] : [.small, .large, .window]
        let actions2 = actions.map { mode in
            UIAction(
                title: showingSearchPlaceholder && mode == .large ? "Normal" : mode.title,
                state: (displayMode == mode || (showingSearchPlaceholder && mode == .large && displayMode == .small)) ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                guard self.displayMode != mode else { return }
                self.displayMode = mode
                PagesDisplayMode.persisted = mode
                self.displayMenuTrigger.menu = self.buildDisplayMenu()
                self.displayButton.alpha = self.sidebarControlsLocked ? 0.38 : 1
                self.displayButton.isHidden = false
                self.onDisplayModeChanged?(mode)
                UIView.performWithoutAnimation {
                    self.refreshAllCards()
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                    self.centerPageCard(at: self.activePageIndex, animated: false)
                }
            }
        }
        return UIMenu(children: actions2)
    }

    private func updateModeVisibility() {
        let isOutline = (sectionSegmented.selectedSegmentIndex == 1)
        let selecting = isMultiSelectMode && !isOutline

        titleLabel.text = showingSearchPlaceholder ? "Dokument durchsuchen" : (isOutline ? "Gliederung" : "Seiten")
        titleLabel.isHidden = selecting
        titleLabel.alpha = selecting ? 0 : 1
        titleLabel.transform = .identity
        closeButton.isHidden = selecting
        closeButton.alpha = selecting ? 0 : 1
        closeButton.transform = .identity
        sectionSegmented.isHidden = selecting || showingSearchPlaceholder
        sectionSegmented.alpha = (selecting || showingSearchPlaceholder) ? 0 : 1
        sectionSegmented.transform = .identity
        controlsRow.isHidden = selecting || isOutline
        controlsRow.alpha = (selecting || isOutline) ? 0 : 1
        controlsRow.transform = .identity

        selectAllGlassButton.isHidden = !selecting
        selectAllGlassButton.alpha = selecting ? 1 : 0
        selectAllGlassButton.transform = .identity
        selectDoneButton.isHidden = !selecting
        selectDoneButton.alpha = selecting ? 1 : 0
        selectDoneButton.transform = .identity
        multiSelectActionsScroll.isHidden = !selecting
        multiSelectActionsScroll.alpha = selecting ? 1 : 0
        multiSelectActionsScroll.transform = .identity

        pagesBodyContainer.isHidden = isOutline
        outlineBodyContainer.isHidden = !isOutline

        // V221 (#9): „bei Lupe NUR Darstellung! KEINE Suchleiste, KEIN „Alle Seiten",
        // KEIN „Auswählen"!; Lupe+Seitenleiste NIE zusammen" — DER Knotenpunkt: jeder
        // Refresh erzwingt hier den Such-Modus (NUR „Darstellung" in der Reihe, kein
        // Suchfeld, kein Kartenraster) bzw. räumt ihn wieder ab.
        filterButton.isHidden = showingSearchPlaceholder
        selectButton.isHidden = showingSearchPlaceholder
        // V225 (#2c): das Liquid-Glass-Suchfeld ist im Such-Modus sichtbar (V221-9
        // „KEINE Suchleiste" wurde damit bewusst ersetzt).
        searchGlassPill.isHidden = !showingSearchPlaceholder
        // V227 (#4): „Sortieren nach" NUR in der Dokument-Suche.
        sortButton.isHidden = !showingSearchPlaceholder
        if showingSearchPlaceholder {
            searchFooterView.isHidden = isSearchOCRUnavailable
            refreshSearchFooter()
        } else {
            searchFooterView.isHidden = true
        }
        if showingSearchPlaceholder {
            gridScrollView.isHidden = true
            searchResultsScroll.isHidden = false
            addPageEndTile.isHidden = true
            addPageEndTile.alpha = 0
            emptyStateLabel.isHidden = true
            for card in cardViews {
                card.setMultiSelectMode(false, animated: false)
            }
            updateSelectAllButtonTitle()
            return
        }
        searchResultsScroll.isHidden = true

        if filterMode == .bookmarksOnly && displayedModelIndices.isEmpty {
            gridScrollView.isHidden = true
            addPageEndTile.isHidden = true
            emptyStateLabel.text = "Keine Lesezeichen vorhanden."
            emptyStateLabel.isHidden = false
        } else {
            gridScrollView.isHidden = false
            let showAdd = !selecting && filterMode == .allPages
            addPageEndTile.isHidden = !showAdd
            addPageEndTile.alpha = showAdd ? 1 : 0
            emptyStateLabel.isHidden = true
        }

        for card in cardViews {
            let modelIdx = card.pageIndex
            card.setMultiSelectMode(selecting, animated: false)
            card.isMultiSelected = selectedPageIndices.contains(modelIdx)
            card.isActivePage = (modelIdx == activePageIndex)
        }
        updateSelectAllButtonTitle()
    }

    private func updateSelectAllButtonTitle() {
        let total = displayedModelIndices.count
        let selectedVisible = displayedModelIndices.filter { selectedPageIndices.contains($0) }.count
        let allSelected = total > 0 && selectedVisible >= total
        selectAllGlassButton.setTitleText(allSelected ? "Alle abwählen" : "Alle auswählen")
        updateMultiSelectActionButtonsState()
    }

    private func updateMultiSelectActionButtonsState() {
        let count = selectedPageIndices.count
        let hasSelection = count > 0
        let canDelete = hasSelection && (pageSummaries.count - count >= 1)
        for btn in multiSelectActionButtons {
            let enabled = (btn.tag == 4) ? canDelete : hasSelection
            btn.isEnabled = enabled
            btn.alpha = enabled ? 1.0 : 0.36
        }
    }

    // MARK: - Cards Management & Async Live Thumbnails

    private func makeCard(for modelIdx: Int) -> SidebarPageCardView {
        let card = SidebarPageCardView(frame: .zero)
        card.pageIndex = modelIdx
        if pageSummaries.indices.contains(modelIdx) {
            card.accessibilityIdentifier = pageSummaries[modelIdx].id.uuidString
        }
        card.onTap = { [weak self] tappedIdx in
            self?.handleCardTapped(at: tappedIdx)
        }
        card.onRequestDelete = { [weak self, weak card] delIdx in
            guard let self else { return }
            if let card, let handler = self.onRequestConfirmDeletePage {
                handler(delIdx, card)
            } else {
                self.confirmAndDeletePage(at: delIdx)
            }
        }
        card.onRequestMenu = { [weak self] idx, cardView, chevronView in
            self?.onRequestPageMenu?(idx, cardView, chevronView)
        }
        card.onToggleBookmark = { [weak self] bmIdx in
            self?.handleBookmarkToggled(at: bmIdx)
        }
        return card
    }

    private func rebuildCards() {
        for c in cardViews { c.removeFromSuperview() }
        cardViews.removeAll()
        for modelIdx in displayedModelIndices {
            let card = makeCard(for: modelIdx)
            gridScrollView.addSubview(card)
            cardViews.append(card)
        }
        refreshAllCards()
    }

    /// V187 (#13): Animates trashing, creating, copying/pasting, and reordering pages:
    /// added pages fade in + scale up while existing pages smoothly slide to make room;
    /// removed pages fade out + scale down while remaining pages smoothly close the gap.
    private func rebuildCardsAnimated(previousIDs: [UUID], nextIDs: [UUID]) {
        var oldCardByID: [UUID: SidebarPageCardView] = [:]
        var oldFrameByID: [UUID: CGRect] = [:]
        for (idx, id) in previousIDs.enumerated() where cardViews.indices.contains(idx) {
            let card = cardViews[idx]
            oldCardByID[id] = card
            oldFrameByID[id] = card.frame
        }
        let oldAddTileFrame = addPageEndTile.frame
        let wasAddTileVisible = !addPageEndTile.isHidden
        let nextIDSet = Set(nextIDs)

        var removedCards: [SidebarPageCardView] = []
        for (id, card) in oldCardByID where !nextIDSet.contains(id) {
            card.isUserInteractionEnabled = false
            removedCards.append(card)
        }

        var nextCards: [SidebarPageCardView] = []
        var insertedCards: [SidebarPageCardView] = []
        var survivingCards: [(SidebarPageCardView, CGRect)] = []
        nextCards.reserveCapacity(displayedModelIndices.count)

        for modelIdx in displayedModelIndices {
            let id = pageSummaries[modelIdx].id
            if let reused = oldCardByID[id] {
                reused.layer.removeAllAnimations()
                reused.transform = .identity
                reused.alpha = 1
                reused.pageIndex = modelIdx
                reused.accessibilityIdentifier = id.uuidString
                nextCards.append(reused)
                if let prevFrame = oldFrameByID[id] {
                    survivingCards.append((reused, prevFrame))
                }
            } else {
                let card = makeCard(for: modelIdx)
                gridScrollView.addSubview(card)
                nextCards.append(card)
                insertedCards.append(card)
            }
        }
        cardViews = nextCards
        refreshAllCards()

        // Compute target frames via standard `layoutGridCards()`, capture them, then restore
        // starting positions for the spring transition.
        layoutGridCards()
        let targetFrames = cardFramesCache
        let targetAddTileFrame = addPageEndTile.frame

        for (card, prevFrame) in survivingCards {
            card.frame = prevFrame
        }
        for card in insertedCards {
            card.alpha = 0
            card.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        }
        if wasAddTileVisible && !addPageEndTile.isHidden {
            addPageEndTile.frame = oldAddTileFrame
        }
        for r in removedCards {
            gridScrollView.sendSubviewToBack(r)
        }

        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.84, initialSpringVelocity: 0.18,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            for (idx, card) in self.cardViews.enumerated() where targetFrames.indices.contains(idx) {
                card.transform = .identity
                card.alpha = 1
                card.frame = targetFrames[idx]
            }
            if !self.addPageEndTile.isHidden {
                self.addPageEndTile.frame = targetAddTileFrame
            }
            for r in removedCards {
                r.alpha = 0
                r.transform = CGAffineTransform(scaleX: 0.70, y: 0.70)
            }
        } completion: { _ in
            for r in removedCards {
                r.removeFromSuperview()
            }
            self.loadVisibleThumbnails()
        }
    }

    private func handleBookmarkToggled(at modelIdx: Int) {
        guard pageSummaries.indices.contains(modelIdx) else { return }
        let s = pageSummaries[modelIdx]
        let nextState = !s.isBookmarked
        if filterMode == .bookmarksOnly {
            if !nextState {
                unbookmarkedWhileFiltered.insert(s.id)
            } else {
                unbookmarkedWhileFiltered.remove(s.id)
            }
        }
        pageSummaries[modelIdx] = PageSummary(
            id: s.id,
            index: s.index,
            revision: s.revision,
            template: s.template,
            strokes: s.strokes,
            isBookmarked: nextState,
            outlineTitle: s.outlineTitle,
            isUnloaded: s.isUnloaded
        )
        if let card = cardViews.first(where: { $0.pageIndex == modelIdx }) {
            card.isBookmarked = nextState
        }
        onToggleBookmark?(modelIdx)
    }

    /// V116 (#9): Duplicate directly from the card menu, then slide to the copy just
    /// like a freshly added page (the host performs the actual duplication + jump).
    private func requestDuplicatePage(at index: Int) {
        guard pageSummaries.indices.contains(index) else { return }
        onDuplicatePage?(index)
    }

    private func refreshAllCards() {
        let canDelete = pageSummaries.count > 1
        let selecting = isMultiSelectMode && sectionSegmented.selectedSegmentIndex == 0
        for (slot, card) in cardViews.enumerated() where displayedModelIndices.indices.contains(slot) {
            let modelIdx = displayedModelIndices[slot]
            guard pageSummaries.indices.contains(modelIdx) else { continue }
            let summary = pageSummaries[modelIdx]
            card.pageIndex = modelIdx
            card.configure(
                pageNumber: modelIdx + 1,
                outlineTitle: summary.outlineTitle,
                aspectRatio: summary.template.aspectRatio,
                isActive: modelIdx == activePageIndex,
                isMultiSelect: selecting,
                isSelected: selectedPageIndices.contains(modelIdx),
                canDelete: canDelete,
                isBookmarked: summary.isBookmarked)
        }
        loadVisibleThumbnails()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === gridScrollView else { return }
        loadVisibleThumbnails()
    }

    private func loadVisibleThumbnails() {
        guard !cardViews.isEmpty else { return }
        let viewport = gridScrollView.bounds
        let preloadRect = viewport.height > 1
            ? viewport.insetBy(dx: 0, dy: -viewport.height * 0.75)
            : CGRect(x: 0, y: 0, width: max(320, bounds.width), height: 1200)
        for (slot, card) in cardViews.enumerated() where displayedModelIndices.indices.contains(slot) {
            let frame = cardFramesCache.indices.contains(slot) ? cardFramesCache[slot] : card.frame
            if viewport.height <= 1 {
                guard slot < 12 else { break }
            } else if !frame.isEmpty && !frame.intersects(preloadRect) {
                continue
            }
            let modelIdx = displayedModelIndices[slot]
            guard pageSummaries.indices.contains(modelIdx) else { continue }
            loadThumbnail(for: pageSummaries[modelIdx], into: card)
        }
    }

    private func loadThumbnail(for summary: PageSummary, into card: SidebarPageCardView?) {
        let aspect = summary.template.aspectRatio
        let widthBucket = displayMode == .large ? 480 : 300
        let key = ThumbCacheKey(
            id: summary.id,
            revision: summary.revision,
            aspectKey: Int(round(aspect * 100)),
            widthBucket: widthBucket)
        if let cached = thumbCache[key] {
            card?.setThumbnailImage(cached)
            for row in outlineRowViews where row.pageID == summary.id && row.pageRevision == summary.revision {
                row.setThumbnailImage(cached, aspectRatio: aspect)
            }
            return
        }
        // V202 (#1b): never render (and never cache!) the blank white stub of a lazily
        // unloaded page — ask the host for the real content instead. When it arrives, the
        // revision bump re-runs `loadThumbnail` and renders the filled page.
        if summary.isUnloaded {
            requestPageContent(summary.index) // V203 (#1b): batched, not one-by-one.
            return
        }
        let targetID = summary.id
        let targetRev = summary.revision
        let pixelW = CGFloat(widthBucket)
        let pixelH = max(40, min(920, ceil(pixelW * aspect)))

        guard !inFlightKeys.contains(key) else { return }
        inFlightKeys.insert(key)

        let template = summary.template
        let strokes = summary.strokes
        renderQueue.async { [weak self] in
            let image = PassivePageRenderer.render(
                strokes: strokes,
                template: template,
                pixelSize: CGSize(width: pixelW, height: pixelH))
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlightKeys.remove(key)
                guard let image else { return }
                self.thumbCache[key] = image
                self.thumbCacheOrder.append(key)
                if self.thumbCacheOrder.count > 180 {
                    let evicted = self.thumbCacheOrder.removeFirst()
                    self.thumbCache.removeValue(forKey: evicted)
                }
                if let matchSummary = self.pageSummaries.first(where: { $0.id == targetID }),
                   matchSummary.revision == targetRev {
                    if let card = self.cardViews.first(where: { $0.pageIndex == matchSummary.index }) {
                        card.setThumbnailImage(image)
                    }
                    for row in self.outlineRowViews where row.pageID == targetID && row.pageRevision == targetRev {
                        row.setThumbnailImage(image, aspectRatio: matchSummary.template.aspectRatio)
                    }
                }
            }
        }
    }

    private func handleCardTapped(at index: Int) {
        guard pageSummaries.indices.contains(index) else { return }
        if isMultiSelectMode {
            if selectedPageIndices.contains(index) {
                selectedPageIndices.remove(index)
            } else {
                selectedPageIndices.insert(index)
            }
            if let card = cardViews.first(where: { $0.pageIndex == index }) {
                card.isMultiSelected = selectedPageIndices.contains(index)
            }
            updateSelectAllButtonTitle()
            UISelectionFeedbackGenerator().selectionChanged()
            return
        }
        // Re-tapping the already-active page (green border) must perform no jump or scroll.
        if index == activePageIndex {
            return
        }
        if onShouldIgnorePageTap?() == true {
            return
        }
        activePageIndex = index
        for card in cardViews {
            card.isActivePage = (card.pageIndex == index)
        }
        if let card = cardViews.first(where: { $0.pageIndex == index }) {
            onInteraction?(card, false)
        }
        onSelectPage?(index)
    }

    func clearSelectionAndExitMultiSelect(animated: Bool = true) {
        selectedPageIndices.removeAll()
        for card in cardViews {
            card.isMultiSelected = false
        }
        updateSelectAllButtonTitle()
        if isMultiSelectMode {
            setMultiSelectMode(false, animated: animated)
        }
    }

    private func confirmAndDeletePage(at index: Int) {
        guard pageSummaries.count > 1, pageSummaries.indices.contains(index) else { return }
        let presenter = hostViewController ?? nearestViewController()
        let alert = UIAlertController(
            title: "Seite \(index + 1) in den Papierkorb legen?",
            message: "Du kannst diese Aktion jederzeit rückgängig machen.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "In den Papierkorb", style: .destructive) { [weak self] _ in
            self?.onDeletePage?(index)
        })
        if let presenter {
            presenter.present(alert, animated: true)
        } else {
            onDeletePage?(index)
        }
    }

    private func nearestViewController() -> UIViewController? {
        var r: UIResponder? = next
        while let current = r {
            if let vc = current as? UIViewController { return vc }
            r = current.next
        }
        return nil
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onClose?()
    }

    @objc private func sectionSegmentChanged(_ sender: UISegmentedControl) {
        onInteraction?(sender, false)
        let newIdx = sender.selectedSegmentIndex
        let oldIdx = lastRenderedSegmentIndex
        guard newIdx != oldIdx else { return }
        lastRenderedSegmentIndex = newIdx

        if newIdx == 1 && isMultiSelectMode {
            isMultiSelectMode = false
            selectedPageIndices.removeAll()
        }

        // Exact PenSettingsViewController `transitionContent` slide (`0.34s`, `.curveEaseInOut`,
        // full-width transform slide, stationary divider, no alpha fade).
        let toOutline = (newIdx == 1)
        let outgoing = toOutline ? pagesBodyContainer : outlineBodyContainer
        let incoming = toOutline ? outlineBodyContainer : pagesBodyContainer
        let slideWidth = max(120, sectionBodyClipContainer.bounds.width > 1 ? sectionBodyClipContainer.bounds.width : bounds.width)
        let enterOffset: CGFloat = toOutline ? slideWidth : -slideWidth
        let exitOffset: CGFloat = toOutline ? -slideWidth : slideWidth

        sectionSlideToken &+= 1
        let slideToken = sectionSlideToken

        titleLabel.text = toOutline ? "Gliederung" : "Seiten"

        incoming.layer.removeAllAnimations()
        outgoing.layer.removeAllAnimations()
        incoming.isHidden = false
        incoming.alpha = 1
        outgoing.alpha = 1
        incoming.transform = CGAffineTransform(translationX: enterOffset, y: 0)

        UIView.animate(
            withDuration: 0.34,
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]
        ) {
            outgoing.transform = CGAffineTransform(translationX: exitOffset, y: 0)
            incoming.transform = .identity
        } completion: { _ in
            guard self.sectionSlideToken == slideToken else { return }
            outgoing.isHidden = true
            outgoing.transform = .identity
            outgoing.alpha = 1
        }
    }

    @objc private func enterMultiSelectTapped() {
        onInteraction?(selectButton, selectButton.wasPressedByPencil)
        setMultiSelectMode(true, animated: true)
    }

    @objc private func exitMultiSelectTapped() {
        onInteraction?(selectDoneButton, selectDoneButton.wasPressedByPencil)
        setMultiSelectMode(false, animated: true)
    }

    /// V110 (#12): Smoothly animates entering and leaving Multi-Select ("Auswählen") mode
    /// (header crossfade/slide, divider + grid height transition, and card checkbox/border transitions).
    private func setMultiSelectMode(_ enabled: Bool, animated: Bool) {
        guard isMultiSelectMode != enabled else { return }
        isMultiSelectMode = enabled
        selectedPageIndices.removeAll()
        updateSelectAllButtonTitle()

        guard animated, window != nil else {
            updateModeVisibility()
            setNeedsLayout()
            return
        }

        let isOutline = (sectionSegmented.selectedSegmentIndex == 1)
        let selecting = enabled && !isOutline

        let normalViews: [UIView] = [titleLabel, closeButton, sectionSegmented, controlsRow]
        let multiViews: [UIView] = [selectAllGlassButton, selectDoneButton, multiSelectActionsScroll]

        if selecting {
            for v in multiViews {
                v.isHidden = false
                v.alpha = 0
                v.transform = CGAffineTransform(translationX: 0, y: 8)
            }
        } else {
            for v in normalViews {
                if v === controlsRow && isOutline { continue }
                v.isHidden = false
                v.alpha = 0
                v.transform = CGAffineTransform(translationX: 0, y: -8)
            }
        }

        for card in cardViews {
            card.isMultiSelected = false
            card.isActivePage = (card.pageIndex == activePageIndex)
            card.setMultiSelectMode(selecting, animated: true)
        }

        if !selecting && filterMode == .allPages {
            addPageEndTile.isHidden = false
            addPageEndTile.alpha = 0
        }
        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            usingSpringWithDamping: 0.88,
            initialSpringVelocity: 0.14,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            if selecting {
                for v in normalViews {
                    v.alpha = 0
                    v.transform = CGAffineTransform(translationX: 0, y: -8)
                }
                for v in multiViews {
                    v.alpha = 1
                    v.transform = .identity
                }
                self.addPageEndTile.alpha = 0
            } else {
                for v in multiViews {
                    v.alpha = 0
                    v.transform = CGAffineTransform(translationX: 0, y: 8)
                }
                for v in normalViews {
                    if v === self.controlsRow && isOutline {
                        v.alpha = 0
                    } else {
                        v.alpha = 1
                        v.transform = .identity
                    }
                }
                if self.filterMode == .allPages {
                    self.addPageEndTile.alpha = 1
                }
            }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        } completion: { _ in
            guard self.isMultiSelectMode == enabled else { return }
            if selecting {
                for v in normalViews {
                    v.isHidden = true
                    v.transform = .identity
                }
                self.addPageEndTile.isHidden = true
            } else {
                for v in multiViews {
                    v.isHidden = true
                    v.transform = .identity
                }
                if isOutline {
                    self.controlsRow.isHidden = true
                    self.controlsRow.transform = .identity
                }
            }
        }
    }

    @objc private func toggleSelectAllTapped() {
        onInteraction?(selectAllGlassButton, selectAllGlassButton.wasPressedByPencil)
        let visibleSet = Set(displayedModelIndices)
        let allSelected = !visibleSet.isEmpty && visibleSet.isSubset(of: selectedPageIndices)
        if allSelected {
            selectedPageIndices.subtract(visibleSet)
        } else {
            selectedPageIndices.formUnion(visibleSet)
        }
        for card in cardViews {
            card.isMultiSelected = selectedPageIndices.contains(card.pageIndex)
        }
        updateSelectAllButtonTitle()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    @objc private func placeholderActionTapped(_ sender: UIControl) {
        let wasPencil = (sender as? MultiSelectPlaceholderActionButton)?.wasPressedByPencil ?? false
        onInteraction?(sender, wasPencil)
        let sorted = selectedPageIndices.filter { pageSummaries.indices.contains($0) }.sorted()
        guard !sorted.isEmpty else { return }
        switch sender.tag {
        case 0:
            // V185 (#4): Keep multi-select mode and selected pages active after copying.
            onCopySelectedPages?(sorted)
        case 1:
            onRotateSelectedPages?(sorted)
        case 2:
            onMoveSelectedPages?(sorted, sender)
        case 3:
            onExportSelectedPages?(sorted, sender)
        case 4:
            guard pageSummaries.count - sorted.count >= 1 else { return }
            onDeleteSelectedPages?(sorted, sender)
        default:
            break
        }
    }

    // MARK: - Long-Press Drag-and-Drop Reordering (PenPaletteViewController-style Live Empty Gap)

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === longPressRecognizer {
            return !isMultiSelectMode &&
                   sectionSegmented.selectedSegmentIndex == 0 &&
                   filterMode == .allPages &&
                   pageSummaries.count > 1
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        let locInSelf = recognizer.location(in: self)
        let locInScroll = recognizer.location(in: gridScrollView)

        switch recognizer.state {
        case .began:
            onBeginDrag?()
            guard let hitIdx = cardViews.firstIndex(where: { $0.frame.contains(locInScroll) }) else { return }
            let card = cardViews[hitIdx]
            dragOriginIndex = hitIdx
            dragCurrentIndex = hitIdx
            draggingCard = card
            gridScrollView.isScrollEnabled = false
            // V230 (#7): Jetzt darf der zweite Finger scrollen, während dieser
            // Finger die Karte hält.
            dragScrollPanRecognizer?.isEnabled = true
            UISelectionFeedbackGenerator().selectionChanged()

            if let snap = card.snapshotView(afterScreenUpdates: false) {
                let startFrame = card.convert(card.bounds, to: self)
                snap.frame = startFrame
                snap.layer.shadowColor = UIColor.black.cgColor
                snap.layer.shadowOpacity = 0.28
                snap.layer.shadowRadius = 14
                snap.layer.shadowOffset = CGSize(width: 0, height: 8)
                addSubview(snap)
                dragGhostView = snap
                dragTouchOffset = CGPoint(x: startFrame.midX - locInSelf.x,
                                          y: startFrame.midY - locInSelf.y)
                // Hide original card cleanly so a live empty slot remains in the grid!
                card.alpha = 0
                UIView.animate(withDuration: 0.16) {
                    snap.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
                }
            }

        case .changed:
            guard let ghost = dragGhostView else { return }
            ghost.center = CGPoint(x: locInSelf.x + dragTouchOffset.x,
                                   y: locInSelf.y + dragTouchOffset.y)
            dragLastSelfY = locInSelf.y
            updateDragAutoScroll()
            updateDragReorderTarget(forGhostCenterInSelf: ghost.center)

        case .ended:
            stopDragAutoScroll()
            let origin = dragOriginIndex
            let finalIdx = dragCurrentIndex
            if let card = draggingCard, let ghost = dragGhostView {
                let targetFrame = card.convert(card.bounds, to: self)
                UIView.animate(withDuration: 0.26, delay: 0,
                               usingSpringWithDamping: 0.84, initialSpringVelocity: 0.12,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    ghost.transform = .identity
                    ghost.frame = targetFrame
                    ghost.layer.shadowOpacity = 0.08
                } completion: { _ in
                    card.alpha = 1
                    ghost.removeFromSuperview()
                    self.dragGhostView = nil
                    self.draggingCard = nil
                    self.dragOriginIndex = nil
                    self.dragCurrentIndex = nil
                    self.dragScrollPanRecognizer?.isEnabled = false
                    self.gridScrollView.isScrollEnabled = true
                    if let o = origin, let f = finalIdx, o != f {
                        // V116 (#9): Firm haptic confirmation once the page drop settles.
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        self.onMovePage?(o, f)
                    } else {
                        self.refreshAllCards()
                        self.setNeedsLayout()
                    }
                }
            } else {
                finishCancelledDrag()
            }

        case .cancelled, .failed:
            finishCancelledDrag()

        default:
            break
        }
    }

    /// V230 (#7): Zweiter Finger scrollt die Liste, während der erste Finger die
    /// Karte gedrückt hält — die Karte bleibt unter dem ersten Finger, die
    /// Slots wandern darunter hindurch (Reorder-Ziel wird sofort neu bestimmt).
    @objc private func handleDragScrollPan(_ recognizer: UIPanGestureRecognizer) {
        guard draggingCard != nil, let ghost = dragGhostView else { return }
        let dy = recognizer.translation(in: gridScrollView).y
        recognizer.setTranslation(.zero, in: gridScrollView)
        guard abs(dy) > 0.1 else { return }
        let maxY = max(0, gridScrollView.contentSize.height - gridScrollView.bounds.height)
        let nextY = min(maxY, max(0, gridScrollView.contentOffset.y - dy))
        if abs(nextY - gridScrollView.contentOffset.y) > 0.1 {
            gridScrollView.contentOffset.y = nextY
            updateDragReorderTarget(forGhostCenterInSelf: ghost.center)
        }
        if recognizer.state == .ended || recognizer.state == .cancelled {
            recognizer.setTranslation(.zero, in: gridScrollView)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // V230 (#7): Scroll-Pan (2. Finger) gleichzeitig mit dem Long-Press-Drag
        // (1. Finger) erlauben.
        if gestureRecognizer === dragScrollPanRecognizer && otherGestureRecognizer === longPressRecognizer {
            return true
        }
        if gestureRecognizer === longPressRecognizer && otherGestureRecognizer === dragScrollPanRecognizer {
            return true
        }
        return false
    }

    private func updateDragReorderTarget(forGhostCenterInSelf centerInSelf: CGPoint) {
        guard let currentIdx = dragCurrentIndex,
              cardFramesCache.count == cardViews.count else { return }
        let ptInScroll = convert(centerInSelf, to: gridScrollView)

        var bestIdx = currentIdx
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (i, slotRect) in cardFramesCache.enumerated() {
            let d = hypot(ptInScroll.x - slotRect.midX, ptInScroll.y - slotRect.midY)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        guard bestIdx != currentIdx else { return }

        let movedCard = cardViews.remove(at: currentIdx)
        cardViews.insert(movedCard, at: bestIdx)
        let movedSummary = pageSummaries.remove(at: currentIdx)
        pageSummaries.insert(movedSummary, at: bestIdx)
        if activePageIndex == currentIdx {
            activePageIndex = bestIdx
        } else if currentIdx < activePageIndex && bestIdx >= activePageIndex {
            activePageIndex -= 1
        } else if currentIdx > activePageIndex && bestIdx <= activePageIndex {
            activePageIndex += 1
        }
        for (i, c) in cardViews.enumerated() {
            c.pageIndex = i
            c.updatePageNumberOnly(i + 1)
        }
        dragCurrentIndex = bestIdx
        UISelectionFeedbackGenerator().selectionChanged()

        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.82, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.layoutGridCards()
        }
    }

    private func updateDragAutoScroll() {
        let topZone = gridScrollView.frame.minY + 46
        let bottomZone = gridScrollView.frame.maxY - 46
        let needs = dragLastSelfY < topZone || dragLastSelfY > bottomZone
        if needs && dragAutoScrollLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(stepDragAutoScroll))
            link.add(to: .main, forMode: .common)
            dragAutoScrollLink = link
        } else if !needs {
            stopDragAutoScroll()
        }
    }

    private func stopDragAutoScroll() {
        dragAutoScrollLink?.invalidate()
        dragAutoScrollLink = nil
    }

    @objc private func stepDragAutoScroll() {
        guard let ghost = dragGhostView else { stopDragAutoScroll(); return }
        let topZone = gridScrollView.frame.minY + 46
        let bottomZone = gridScrollView.frame.maxY - 46
        var dy: CGFloat = 0
        if dragLastSelfY < topZone {
            dy = -8.0 * min(1, (topZone - dragLastSelfY) / 46)
        } else if dragLastSelfY > bottomZone {
            dy = 8.0 * min(1, (dragLastSelfY - bottomZone) / 46)
        }
        guard abs(dy) > 0.1 else { return }
        let maxY = max(0, gridScrollView.contentSize.height - gridScrollView.bounds.height)
        let nextY = min(maxY, max(0, gridScrollView.contentOffset.y + dy))
        if abs(nextY - gridScrollView.contentOffset.y) > 0.1 {
            gridScrollView.contentOffset.y = nextY
            updateDragReorderTarget(forGhostCenterInSelf: ghost.center)
        }
    }

    private func finishCancelledDrag() {
        stopDragAutoScroll()
        dragScrollPanRecognizer?.isEnabled = false
        draggingCard?.alpha = 1
        dragGhostView?.removeFromSuperview()
        dragGhostView = nil
        draggingCard = nil
        dragOriginIndex = nil
        dragCurrentIndex = nil
        gridScrollView.isScrollEnabled = true
        rebuildCards()
        setNeedsLayout()
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }

        let pad: CGFloat = isWindowPresentation ? 20 : 14
        let isOutline = (sectionSegmented.selectedSegmentIndex == 1)
        let selecting = isMultiSelectMode && !isOutline
        let topPad: CGFloat = isSheetPresentation ? 6 : 14
        let closeSide: CGFloat = 38

        var cursorY = topPad

        // Always keep BOTH Normal and Multi-Select header layouts valid (using bounds+center
        // so active enter/exit transforms never clash with frame assignment!).
        let normalTitleY = topPad
        let segH: CGFloat = 34
        let segY = normalTitleY + closeSide + 10
        let controlsH: CGFloat = 28
        let normalRowW = max(120, w - pad * 2)

        func applyRestingRect(_ view: UIView, _ rect: CGRect) {
            view.bounds = CGRect(origin: .zero, size: rect.size)
            view.center = CGPoint(x: rect.midX, y: rect.midY)
        }

        applyRestingRect(titleLabel, CGRect(x: pad, y: normalTitleY,
                                            width: max(60, w - pad * 2 - closeSide - 8), height: closeSide))
        applyRestingRect(closeButton, CGRect(x: w - pad - closeSide, y: normalTitleY,
                                             width: closeSide, height: closeSide))
        applyRestingRect(sectionSegmented, CGRect(x: pad, y: segY, width: normalRowW, height: segH))

        let doneX = w - pad - closeSide
        let pillMaxW = max(136, min(220, doneX - pad - 12))
        applyRestingRect(selectDoneButton, CGRect(x: doneX, y: topPad, width: closeSide, height: closeSide))
        applyRestingRect(selectAllGlassButton, CGRect(x: pad, y: topPad, width: pillMaxW, height: closeSide))
        let multiBarY = topPad + closeSide + 12
        let multiBarH: CGFloat = 54
        applyRestingRect(multiSelectActionsScroll, CGRect(x: 0, y: multiBarY, width: w, height: multiBarH))
        // V207 (#3): 72 pt — größer als V206s 60 („zu klein"), kleiner als V205s 78
        // („zu groß"): die Buttons sind gut treffbar, der 5. (Löschen) lugt weiter als
        // SCROLL-HINWEIS heraus und der Strip scrollt horizontal weiter.
        let itemW: CGFloat = 72
        var ax = pad
        for btn in multiSelectActionButtons {
            applyRestingRect(btn, CGRect(x: ax, y: 0, width: itemW, height: multiBarH))
            ax += itemW + 8
        }
        multiSelectActionsScroll.contentSize = CGSize(width: max(w, ax - 8 + pad),
                                                      height: multiBarH)

        // Header divider stays stationary between "Seiten" and "Gliederung" so the slide
        // transition matches PenSettingsViewController 1:1.
        if selecting {
            cursorY = multiBarY + multiBarH + 8
        } else if showingSearchPlaceholder {
            // V225 (#2b): „Die Trennlinie, die die Seitenliste vom Rest trennt, ist weiter
            // unten. Darunter ist nichts. Das soll weiter hoch." — im Such-Modus ist das
            // Klein/Groß/Fenster-Segment VERSTECKT, reservierte aber weiterhin segH+10 →
            // leerer Bereich unter dem Titel. Die Linie rückt direkt unter den Titel.
            cursorY = segY + 10
        } else {
            cursorY = segY + segH + 10
        }

        headerDivider.frame = CGRect(x: 0, y: cursorY, width: w, height: 0.6)
        rightDivider.frame = CGRect(x: w - 0.6, y: 0, width: 0.6, height: h)

        let bodyRect = CGRect(x: 0, y: cursorY + 0.6, width: w, height: max(1, h - cursorY - 0.6))
        sectionBodyClipContainer.frame = bodyRect
        let localBody = CGRect(origin: .zero, size: bodyRect.size)
        for container in [pagesBodyContainer, outlineBodyContainer] {
            container.bounds = localBody
            container.center = CGPoint(x: localBody.midX, y: localBody.midY)
        }

        // Thinner, left-aligned green pills live inside pagesBodyContainer so they slide
        // together with the page grid between "Seiten" and "Gliederung".
        let controlsY: CGFloat = selecting ? 0 : 8
        let visibleControlsH: CGFloat = selecting ? 0 : controlsH
        applyRestingRect(controlsRow, CGRect(x: pad, y: controlsY, width: normalRowW, height: controlsH))
        // V225 (#2c) / V226 (#3): Glass-Pill (42 pt, exakt Hauptsuche) unter der
        // „Darstellung"-Reihe — „ein Stück weiter nach unten" (Abstand 22 statt 6).
        let pillH: CGFloat = 42
        let pillGap: CGFloat = 22
        let searchExtraH: CGFloat = showingSearchPlaceholder ? (pillH + pillGap) : 0
        let pillFrame = CGRect(x: pad, y: controlsY + visibleControlsH + pillGap,
                               width: normalRowW, height: pillH)
        applyRestingRect(searchGlassPill, pillFrame)
        searchGlassView?.frame = searchGlassPill.bounds
        searchGlassIcon.frame = CGRect(x: 13, y: round((pillH - 17) * 0.5), width: 17, height: 17)
        applyRestingRect(searchInputField, CGRect(x: 36, y: 0,
                                                  width: max(20, pillFrame.width - 44), height: pillH))
        let gap: CGFloat = 7
        // V220 (#13): „Bei Lupe nur Darstellung!" — im Such-Modus belegt „Darstellung"
        // die ganze Reihe (keine „Alle Seiten"-/„Auswählen"-Buttons).
        // V227 (#4): daneben der Knopf „Sortieren nach" (Älteste/Neueste).
        let buttons = showingSearchPlaceholder
            ? [displayButton, sortButton]
            : [filterButton, displayButton, selectButton]
        let intrinsicWidths = buttons.map { ceil($0.sizeThatFits(CGSize(width: 400, height: controlsH)).width) }
        let totalIntrinsic = intrinsicWidths.reduce(0, +) + gap * CGFloat(buttons.count - 1)
        let widths: [CGFloat]
        if totalIntrinsic <= normalRowW {
            widths = intrinsicWidths
        } else {
            let avail = max(90, normalRowW - gap * CGFloat(buttons.count - 1))
            let sum = max(1, intrinsicWidths.reduce(0, +))
            widths = intrinsicWidths.map { floor($0 / sum * avail) }
        }
        var bx: CGFloat = 0
        for (btn, bw) in zip(buttons, widths) {
            applyRestingRect(btn, CGRect(x: bx, y: 0, width: bw, height: controlsH))
            bx += bw + gap
        }

        let gridTop: CGFloat = selecting ? 0 : (controlsY + visibleControlsH + 4 + searchExtraH)
        gridScrollView.frame = CGRect(x: 0, y: gridTop, width: localBody.width, height: max(1, localBody.height - gridTop))
        // V218 (#17): Ergebnisliste nimmt im Such-Modus den Body-Bereich ein.
        // V227 (#4): Fußzeile (Trefferzahl + Pfeile) fest am unteren Rand.
        // V228 (#2): Fußzeile höher für die großen grünen Kreis-Pfeile (44 pt).
        let footerH: CGFloat = showingSearchPlaceholder && !isSearchOCRUnavailable ? 56 : 0
        searchFooterView.frame = CGRect(x: 0, y: localBody.height - footerH,
                                        width: localBody.width, height: footerH)
        searchFooterDivider.frame = CGRect(x: pad, y: 0, width: max(40, localBody.width - pad * 2), height: 0.6)
        let circleSide: CGFloat = 44
        let circleY = max(0, (footerH - circleSide) / 2)
        let nextX = localBody.width - pad - circleSide
        let prevX = nextX - circleSide - 8
        searchNextButton.frame = CGRect(x: nextX, y: circleY, width: circleSide, height: circleSide)
        searchPrevButton.frame = CGRect(x: prevX, y: circleY, width: circleSide, height: circleSide)
        searchLoadingIndicator.frame = CGRect(x: pad, y: (footerH - 20) / 2, width: 20, height: 20)
        let statusX = pad + 28
        // V229 (#2): EINZIGE Anzeige „x von y" — linksbündig mit voller
        // Breite bis zu den Pfeilen (nie abgeschnitten, nie Ellipsis).
        searchPositionLabel.frame = CGRect(x: statusX, y: (footerH - 20) / 2,
                                           width: max(60, prevX - 8 - statusX), height: 20)
        searchCountLabel.frame = CGRect(x: statusX, y: (footerH - 20) / 2,
                                        width: 1, height: 20)
        searchResultsScroll.frame = CGRect(x: 0, y: gridTop, width: localBody.width,
                                           height: max(1, localBody.height - gridTop - footerH))
        if isSearchOCRUnavailable, showingSearchPlaceholder {
            // V227 (#4): Hinweis mittig-unten.
            searchHintLabel.frame = CGRect(x: pad + 8, y: localBody.height - 120,
                                           width: max(60, localBody.width - (pad + 8) * 2), height: 66)
        } else {
            searchHintLabel.frame = CGRect(x: pad + 8, y: gridScrollView.frame.midY - 30,
                                           width: max(60, localBody.width - (pad + 8) * 2), height: 60)
        }
        searchHintLabel.textAlignment = .center
        // V229 (#2): Dieselbe Geometrie wie beim Rendern (Header 34 + Zeilen
        // 76, kumulativ) — vorher schrieb diese Schleife i*88/88er-Zeilen und
        // machte alles nach ~444 Treffern unscrollbar.
        layoutSearchRows(width: localBody.width)
        emptyStateLabel.frame = CGRect(x: pad + 8, y: gridScrollView.frame.midY - 24,
                                       width: max(80, w - (pad + 8) * 2), height: 48)
        outlineEmptyLabel.frame = CGRect(x: pad + 8, y: localBody.midY - 24,
                                         width: max(80, w - (pad + 8) * 2), height: 48)
        outlineScrollView.frame = localBody
        layoutOutlineRows()

        layoutGridCards()
        if let pending = pendingCenterPageIndex, gridScrollView.bounds.height > 1 {
            if centerPageCard(at: pending, animated: false) {
                pendingCenterPageIndex = nil
            }
        }
    }

    // MARK: - Gliederung (Outline) Tab List

    private func reloadOutlineEntries() {
        outlineEntries = pageSummaries.compactMap { summary in
            guard let title = summary.outlineTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { return nil }
            return (summary.index, title)
        }
        let hasEntries = !outlineEntries.isEmpty
        outlineEmptyLabel.isHidden = hasEntries
        outlineScrollView.isHidden = !hasEntries

        while outlineRowViews.count < outlineEntries.count {
            let row = OutlineRowView(frame: .zero)
            outlineScrollView.addSubview(row)
            outlineRowViews.append(row)
        }
        while outlineRowViews.count > outlineEntries.count {
            outlineRowViews.popLast()?.removeFromSuperview()
        }
        for (idx, entry) in outlineEntries.enumerated() {
            let row = outlineRowViews[idx]
            let menu = UIMenu(children: [
                UIAction(title: "Umbenennen", image: UIImage(systemName: "pencil")) { [weak self, weak row] _ in
                    guard let self else { return }
                    if let row, let handler = self.onRequestRenameOutline {
                        handler(entry.pageIndex, entry.title, row)
                    } else {
                        self.promptRenameOutline(pageIndex: entry.pageIndex, currentTitle: entry.title)
                    }
                },
                UIAction(title: "Aus Gliederung entfernen",
                         image: UIImage(systemName: "trash"),
                         attributes: .destructive) { [weak self] _ in
                    self?.onDeleteOutline?(entry.pageIndex)
                }
            ])
            row.configure(
                pageID: pageSummaries.indices.contains(entry.pageIndex) ? pageSummaries[entry.pageIndex].id : nil,
                pageRevision: pageSummaries.indices.contains(entry.pageIndex) ? pageSummaries[entry.pageIndex].revision : 0,
                aspectRatio: pageSummaries.indices.contains(entry.pageIndex) ? pageSummaries[entry.pageIndex].template.aspectRatio : 1.414,
                title: entry.title,
                pageText: "S. \(entry.pageIndex + 1)",
                menu: menu)
            if pageSummaries.indices.contains(entry.pageIndex) {
                loadThumbnail(for: pageSummaries[entry.pageIndex], into: nil)
            }
            row.onSelect = { [weak self, weak row] in
                guard let self else { return }
                guard self.onShouldIgnorePageTap?() != true else { return }
                if let row {
                    row.flashTapHighlight()
                    self.onInteraction?(row, false)
                }
                if entry.pageIndex != self.activePageIndex {
                    self.activePageIndex = entry.pageIndex
                    for card in self.cardViews {
                        card.isActivePage = (card.pageIndex == entry.pageIndex)
                    }
                }
                self.onSelectPage?(entry.pageIndex)
            }
        }
        layoutOutlineRows()
    }

    private func layoutOutlineRows() {
        let w = outlineScrollView.bounds.width
        guard w > 1 else { return }
        var y: CGFloat = 6
        for row in outlineRowViews {
            let rowH = row.requiredHeight(forWidth: w)
            row.frame = CGRect(x: 0, y: y, width: w, height: rowH)
            y += rowH
        }
        outlineScrollView.contentSize = CGSize(width: w, height: y + 12)
    }

    private func promptRenameOutline(pageIndex: Int, currentTitle: String) {
        let presenter = hostViewController ?? nearestViewController()
        let alert = UIAlertController(
            title: "Gliederungspunkt umbenennen",
            message: nil,
            preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Unbenannt"
            tf.text = currentTitle
            tf.autocapitalizationType = .sentences
            tf.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.isEmpty {
                self?.onDeleteOutline?(pageIndex)
            } else {
                self?.onRenameOutline?(pageIndex, text)
            }
        })
        presenter?.present(alert, animated: true)
    }

    private func layoutGridCards() {
        let w = gridScrollView.bounds.width
        guard w > 1 else { return }

        let cols = isWindowPresentation ? 4 : displayMode.columnCount
        let sidePad: CGFloat = isWindowPresentation ? 24 : (cols == 3 ? 8 : 10)
        let colGap: CGFloat = isWindowPresentation ? 18 : (cols == 3 ? 7 : 10)
        let rowGap: CGFloat = isWindowPresentation ? 18 : (cols == 3 ? 11 : 13)
        let topPad: CGFloat = isWindowPresentation ? 16 : 10
        let bottomPad: CGFloat = 24
        let footerH: CGFloat = cols == 3 ? 22 : 24
        let borderGap: CGFloat = 3.5

        // Smaller uniform cell slots using a fixed invisible A5-ratio container box
        // (`InkGeometry.pageAspect`) so every page regardless of aspect ratio fits
        // centered inside the same box and all rows keep identical vertical spacing.
        let rawCellW = max(52, floor((w - sidePad * 2 - colGap * CGFloat(cols - 1)) / CGFloat(cols)))
        let maxBoxW: CGFloat = isWindowPresentation ? 156 : (cols == 3 ? 104 : 150)
        let cellW = min(rawCellW, maxBoxW + borderGap * 2)
        let usedRowW = CGFloat(cols) * cellW + CGFloat(cols - 1) * colGap
        let originX = max(sidePad, floor((w - usedRowW) * 0.5))

        let boxW = max(24, cellW - borderGap * 2)
        let boxH = round(boxW * Self.fixedA5Aspect)
        let rowH = boxH + borderGap * 2 + footerH

        cardFramesCache = []
        cardFramesCache.reserveCapacity(cardViews.count)

        let showAddTile = !isMultiSelectMode && filterMode == .allPages
        let totalSlots = cardViews.count + (showAddTile ? 1 : 0)

        var y = topPad
        var slotIdx = 0
        while slotIdx < totalSlots {
            let rowEnd = min(totalSlots, slotIdx + cols)
            for idx in slotIdx..<rowEnd {
                let col = idx - slotIdx
                let cx = originX + CGFloat(col) * (cellW + colGap)
                let rect = CGRect(x: cx, y: y, width: cellW, height: rowH)
                if idx < cardViews.count {
                    cardFramesCache.append(rect)
                    cardViews[idx].frame = rect
                } else {
                    addPageEndTile.frame = CGRect(x: cx + borderGap, y: y + borderGap,
                                                  width: boxW, height: boxH)
                }
            }
            y += rowH + rowGap
            slotIdx = rowEnd
        }

        let totalH = max(gridScrollView.bounds.height, y - rowGap + bottomPad)
        gridScrollView.contentSize = CGSize(width: w, height: totalH)
        if let pending = pendingCenterPageIndex, gridScrollView.bounds.height > 1 {
            if centerPageCard(at: pending, animated: false) {
                pendingCenterPageIndex = nil
            }
        }
        loadVisibleThumbnails()
    }
}

// MARK: - Equal-Width Dark Translucent Green Sidebar Pill Button (V110 #12)

private final class GreenSidebarPillButton: UIButton {
    var wasPressedByPencil = false
    private var isPencilHovered = false
    /// V116 (#9): When locked (forced bottom-sheet sidebar) the pill must not open its menu.
    var suppressMenu = false {
        didSet { showsMenuAsPrimaryAction = !suppressMenu && menu != nil }
    }

    private static let darkGreenRest = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.46, blue: 0.27, alpha: 0.72)
            : UIColor(red: 0.11, green: 0.37, blue: 0.21, alpha: 0.74)
    }
    private static let darkGreenHover = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.52, blue: 0.31, alpha: 0.84)
            : UIColor(red: 0.13, green: 0.42, blue: 0.24, alpha: 0.86)
    }
    private static let darkGreenPressed = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.12, green: 0.38, blue: 0.22, alpha: 0.92)
            : UIColor(red: 0.08, green: 0.30, blue: 0.16, alpha: 0.94)
    }

    init(title: String, showsArrow: Bool) {
        super.init(frame: .zero)
        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = Self.darkGreenRest
        cfg.baseForegroundColor = .white
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10)
        cfg.titleLineBreakMode = .byTruncatingTail
        var titleAttr = AttributedString(title)
        titleAttr.font = AppTheme.futuraDemi(11.5)
        cfg.attributedTitle = titleAttr
        if showsArrow {
            let arrowCfg = UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
            cfg.image = UIImage(systemName: "chevron.down", withConfiguration: arrowCfg)
            cfg.imagePlacement = .trailing
            cfg.imagePadding = 3
        }
        configuration = cfg
        isPointerInteractionEnabled = true
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:showsArrow:)") }

    func setTitleText(_ title: String) {
        var cfg = configuration
        var titleAttr = AttributedString(title)
        titleAttr.font = AppTheme.futuraDemi(11.5)
        cfg?.attributedTitle = titleAttr
        configuration = cfg
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateInteractionAppearance()
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isPencilHovered else { return }
        isPencilHovered = hovered
        updateInteractionAppearance()
    }

    private func updateInteractionAppearance() {
        var cfg = configuration
        if isHighlighted {
            cfg?.baseBackgroundColor = Self.darkGreenPressed
        } else if isPencilHovered {
            cfg?.baseBackgroundColor = Self.darkGreenHover
        } else {
            cfg?.baseBackgroundColor = Self.darkGreenRest
        }
        configuration = cfg
        let targetScale: CGFloat = isHighlighted ? 0.94 : (isPencilHovered ? 1.02 : 1.0)
        UIView.animate(
            withDuration: 0.16,
            delay: 0,
            usingSpringWithDamping: 0.80,
            initialSpringVelocity: 0.2,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
        }
    }
}

// MARK: - Wide Liquid Glass "Alle auswählen" / "Alle abwählen" Pill Button

private final class GlassSelectAllPillButton: UIButton {
    var wasPressedByPencil = false
    private var isPencilHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        applyGlassTitle("Alle auswählen")
        isPointerInteractionEnabled = true
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateScale()
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isPencilHovered else { return }
        isPencilHovered = hovered
        updateScale()
    }

    private func updateScale() {
        let s: CGFloat = isHighlighted ? 0.94 : (isPencilHovered ? 1.02 : 1.0)
        UIView.animate(withDuration: 0.16, delay: 0,
                       usingSpringWithDamping: 0.80, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = CGAffineTransform(scaleX: s, y: s)
        }
    }

    func setTitleText(_ text: String) {
        applyGlassTitle(text)
    }

    private func applyGlassTitle(_ text: String) {
        var attr = AttributedString(text)
        attr.font = AppTheme.futuraDemi(14)
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var glass = UIButton.Configuration.glass()
            glass.attributedTitle = attr
            glass.cornerStyle = .capsule
            glass.baseForegroundColor = AppTheme.ink
            glass.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            configuration = glass
            return
        }
        #endif
        var legacy = UIButton.Configuration.tinted()
        legacy.attributedTitle = attr
        legacy.cornerStyle = .capsule
        legacy.baseBackgroundColor = AppTheme.modeRest
        legacy.baseForegroundColor = AppTheme.ink
        legacy.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        configuration = legacy
    }
}

// MARK: - Multi-Select Placeholder Action Button (Icon + Label + Hover/Press Animations)

private final class MultiSelectPlaceholderActionButton: UIControl {
    var wasPressedByPencil = false
    private var isPencilHovered = false
    private let iconView = UIImageView()
    private let label = UILabel()

    init(assetName: String, fallbackSymbol: String, title: String, isDestructive: Bool = false) {
        super.init(frame: .zero)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous
        backgroundColor = .clear

        let iconSize: CGFloat = 22
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            iconView.image = UIGraphicsImageRenderer(size: CGSize(width: iconSize, height: iconSize)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: iconSize, height: iconSize))
            }.withRenderingMode(.alwaysOriginal)
        } else {
            let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            iconView.image = UIImage(systemName: fallbackSymbol, withConfiguration: cfg)
            iconView.tintColor = isDestructive ? .systemRed : AppTheme.penSelection
        }
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        label.text = title
        label.font = AppTheme.futuraMedium(11)
        label.textColor = isDestructive ? .systemRed : AppTheme.ink
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        addSubview(label)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:fallbackSymbol:title:isDestructive:)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateAppearance()
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isPencilHovered else { return }
        isPencilHovered = hovered
        updateAppearance()
    }

    private func updateAppearance() {
        let targetBg: UIColor = isHighlighted ? AppTheme.pressed : (isPencilHovered ? AppTheme.hover : .clear)
        let targetScale: CGFloat = isHighlighted ? 0.93 : (isPencilHovered ? 1.03 : 1.0)
        UIView.animate(
            withDuration: 0.16,
            delay: 0,
            usingSpringWithDamping: 0.80,
            initialSpringVelocity: 0.2,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.backgroundColor = targetBg
            self.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = CGRect(x: (bounds.width - 22) * 0.5, y: 6, width: 22, height: 22)
        label.frame = CGRect(x: 2, y: 31, width: max(10, bounds.width - 4), height: 16)
    }
}

// MARK: - V109 (#12) / V110 (#12) Sharp-Cornered Shadow Page Thumbnail Card with Dark Green Active Border

private final class SidebarPageCardView: UIView, UIGestureRecognizerDelegate {
    /// V110 (#12): Dark green border & active page accent color.
    private static let activeDarkGreen = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.54, blue: 0.32, alpha: 1.0)
            : UIColor(red: 0.11, green: 0.38, blue: 0.21, alpha: 1.0)
    }

    var pageIndex: Int = 0
    var onTap: ((Int) -> Void)?
    var onRequestDelete: ((Int) -> Void)?
    /// Opens the custom speech-bubble page menu (`SidebarPageMenuPopoverViewController`).
    var onRequestMenu: ((Int, UIView, UIView) -> Void)?
    var onToggleBookmark: ((Int) -> Void)?

    var isActivePage: Bool = false {
        didSet { updateBorderState(animated: false) }
    }
    var isMultiSelectMode: Bool = false {
        didSet { updateSelectionBadgeState(animated: false) }
    }
    var isMultiSelected: Bool = false {
        didSet {
            selectBadge.isChecked = isMultiSelected
        }
    }
    var isBookmarked: Bool = false {
        didSet { refreshBookmarkIcon() }
    }

    private var aspectRatio: CGFloat = 1.414
    private var canDelete: Bool = true
    private var isCardHovered: Bool = false
    private var isCardPressed: Bool = false
    private var isChevronHovered: Bool = false
    private var isChevronPressed: Bool = false

    /// Outer dark-green border container with 4.5 pt breathing gap around the sharp page preview.
    private let activeBorderView = UIView()
    private let shadowContainer = UIView()
    private let thumbnailImageView = UIImageView()
    private let bookmarkButton = UIButton(type: .custom)
    private let bookmarkIconView = UIImageView()
    private let pageNumberLabel = UILabel()
    private let outlineLabel = UILabel()
    private let menuChevronButton = UIButton(type: .system)
    private let selectBadge = SelectionCircleBadge(frame: .zero)
    private var cachedThumbPatchLuma: CGFloat?
    private var cachedThumbRef: UIImage?
    private var cachedThumbRect: CGRect = .zero
    private var cachedBookmarkRect: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false

        // V110 (#12): Dark green border with breathing gap around the active page preview
        activeBorderView.backgroundColor = .clear
        activeBorderView.layer.cornerRadius = 3.5
        activeBorderView.layer.borderWidth = 2.6
        activeBorderView.layer.borderColor = Self.activeDarkGreen.cgColor
        activeBorderView.isUserInteractionEnabled = false
        activeBorderView.isHidden = true
        activeBorderView.alpha = 0
        addSubview(activeBorderView)

        // Sharp-cornered, borderless drop-shadow paper preview
        shadowContainer.backgroundColor = .clear
        shadowContainer.layer.shadowColor = UIColor.black.cgColor
        shadowContainer.layer.shadowOpacity = 0.20
        shadowContainer.layer.shadowRadius = 7
        shadowContainer.layer.shadowOffset = CGSize(width: 0, height: 3)
        shadowContainer.isUserInteractionEnabled = false
        addSubview(shadowContainer)

        thumbnailImageView.backgroundColor = .white
        thumbnailImageView.contentMode = .scaleToFill
        thumbnailImageView.layer.cornerRadius = 0 // Sharp corners (not rounded!)
        thumbnailImageView.layer.borderWidth = 0  // No border!
        thumbnailImageView.clipsToBounds = true
        thumbnailImageView.isUserInteractionEnabled = false
        shadowContainer.addSubview(thumbnailImageView)

        bookmarkButton.backgroundColor = .clear
        bookmarkButton.accessibilityLabel = "Lesezeichen umschalten"
        bookmarkButton.addTarget(self, action: #selector(bookmarkTapped), for: .touchUpInside)
        bookmarkIconView.contentMode = .scaleAspectFit
        bookmarkIconView.isUserInteractionEnabled = false
        bookmarkButton.addSubview(bookmarkIconView)
        addSubview(bookmarkButton)

        pageNumberLabel.font = AppTheme.futuraDemi(12)
        pageNumberLabel.textColor = AppTheme.muted
        pageNumberLabel.textAlignment = .left
        pageNumberLabel.isUserInteractionEnabled = false
        addSubview(pageNumberLabel)

        outlineLabel.font = AppTheme.futuraMedium(9.5)
        outlineLabel.textColor = AppTheme.muted
        outlineLabel.textAlignment = .left
        outlineLabel.lineBreakMode = .byTruncatingTail
        outlineLabel.numberOfLines = 1
        outlineLabel.isHidden = true
        outlineLabel.isUserInteractionEnabled = false
        addSubview(outlineLabel)

        // V116 (#9): Thin, chrome-free down arrow — no background tile, no press/hover
        // animation; it only turns blue on hover & touch (see `refreshChevronAppearance`).
        let chevronCfg = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .light)
        menuChevronButton.setImage(UIImage(systemName: "chevron.down", withConfiguration: chevronCfg), for: .normal)
        menuChevronButton.tintColor = AppTheme.muted
        menuChevronButton.backgroundColor = .clear
        menuChevronButton.layer.cornerRadius = 0
        // V116: `adjustsImageWhenHighlighted` / `showsTouchWhenHighlighted` are iOS-15
        // deprecations that are ignored with a `UIButtonConfiguration` — the explicit
        // `configurationUpdateHandler` below owns the highlight state instead.
        menuChevronButton.setImage(menuChevronButton.image(for: .normal)?.withRenderingMode(.alwaysTemplate),
                                   for: .highlighted)
        menuChevronButton.showsMenuAsPrimaryAction = false
        menuChevronButton.accessibilityLabel = "Seitenoptionen"
        menuChevronButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleChevronHover(_:))))
        menuChevronButton.addTarget(self, action: #selector(chevronTouchDown), for: .touchDown)
        menuChevronButton.addTarget(self, action: #selector(chevronTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        menuChevronButton.addTarget(self, action: #selector(chevronTapped), for: .touchUpInside)
        addSubview(menuChevronButton)

        // Bottom-centered larger green circular checkbox (higher inside the paper preview, V110 #6)
        selectBadge.browseSelectedStyle = false
        selectBadge.respectsExternalHidden = true
        selectBadge.isUserInteractionEnabled = false
        selectBadge.isHidden = true
        selectBadge.alpha = 0
        addSubview(selectBadge)

        let tap = UITapGestureRecognizer(target: self, action: #selector(cardTapped))
        tap.delegate = self
        addGestureRecognizer(tap)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleCardHover(_:))))

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.activeBorderView.layer.borderColor = Self.activeDarkGreen.cgColor
            self.updateBorderState(animated: false)
            let dark = self.traitCollection.userInterfaceStyle == .dark
            self.shadowContainer.layer.shadowOpacity = dark ? 0.36 : 0.20
            self.refreshBookmarkIcon()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(pageNumber: Int,
                   outlineTitle: String? = nil,
                   aspectRatio: CGFloat,
                   isActive: Bool,
                   isMultiSelect: Bool,
                   isSelected: Bool,
                   canDelete: Bool,
                   isBookmarked: Bool) {
        self.aspectRatio = max(0.25, min(4.0, aspectRatio))
        self.canDelete = canDelete
        pageNumberLabel.text = "\(pageNumber)"
        let trimmed = outlineTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        outlineLabel.text = trimmed
        outlineLabel.isHidden = trimmed.isEmpty
        isActivePage = isActive
        isMultiSelectMode = isMultiSelect
        isMultiSelected = isSelected
        self.isBookmarked = isBookmarked
        setNeedsLayout()
    }

    func setMultiSelectMode(_ selecting: Bool, animated: Bool) {
        isMultiSelectMode = selecting
        updateSelectionBadgeState(animated: animated)
    }

    func updatePageNumberOnly(_ pageNumber: Int) {
        pageNumberLabel.text = "\(pageNumber)"
    }

    func setThumbnailImage(_ image: UIImage) {
        thumbnailImageView.image = image
        cachedThumbRef = nil
        cachedThumbPatchLuma = nil
        refreshBookmarkIcon()
    }

    @objc private func bookmarkTapped() {
        onToggleBookmark?(pageIndex)
    }

    private func refreshBookmarkIcon() {
        let useWhite: Bool
        let thumbInSelf = shadowContainer.frame
        let bmRect = bookmarkButton.frame
        if !thumbInSelf.isEmpty, !bmRect.isEmpty,
           bmRect.intersects(thumbInSelf),
           let img = thumbnailImageView.image {
            let luma: CGFloat
            if cachedThumbRef === img, cachedThumbRect == thumbInSelf, cachedBookmarkRect == bmRect,
               let cached = cachedThumbPatchLuma {
                luma = cached
            } else {
                luma = Self.sampledPatchLuminance(
                    image: img,
                    thumbRect: thumbInSelf,
                    patchRectInSameSpace: bmRect.insetBy(dx: 4, dy: 4)
                )
                cachedThumbRef = img
                cachedThumbRect = thumbInSelf
                cachedBookmarkRect = bmRect
                cachedThumbPatchLuma = luma
            }
            useWhite = luma < 0.52
        } else {
            useWhite = traitCollection.userInterfaceStyle == .dark
        }

        let name: String
        if isBookmarked {
            name = useWhite ? "B01BookmarkFilledWhite" : "B01BookmarkFilledBlack"
        } else {
            name = useWhite ? "B01BookmarkOutlineWhite" : "B01BookmarkOutlineBlack"
        }
        let img = UIImage(named: name, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        bookmarkIconView.image = img
    }

    private static func sampledPatchLuminance(image: UIImage, thumbRect: CGRect, patchRectInSameSpace: CGRect) -> CGFloat {
        let overlap = thumbRect.intersection(patchRectInSameSpace)
        guard !overlap.isNull, overlap.width > 0.5, overlap.height > 0.5,
              thumbRect.width > 1, thumbRect.height > 1,
              let cg = image.cgImage else { return 1.0 }
        let uMin = max(0, min(1, (overlap.minX - thumbRect.minX) / thumbRect.width))
        let uMax = max(0, min(1, (overlap.maxX - thumbRect.minX) / thumbRect.width))
        let vMin = max(0, min(1, (overlap.minY - thumbRect.minY) / thumbRect.height))
        let vMax = max(0, min(1, (overlap.maxY - thumbRect.minY) / thumbRect.height))
        let cropRect = CGRect(
            x: floor(uMin * CGFloat(cg.width)),
            y: floor(vMin * CGFloat(cg.height)),
            width: max(1, ceil((uMax - uMin) * CGFloat(cg.width))),
            height: max(1, ceil((vMax - vMin) * CGFloat(cg.height)))
        )
        guard let sub = cg.cropping(to: cropRect) else { return 1.0 }
        var rgba = [UInt8](repeating: 255, count: 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 1.0 }
        ctx.interpolationQuality = .low
        ctx.draw(sub, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = CGFloat(rgba[0]) / 255.0
        let g = CGFloat(rgba[1]) / 255.0
        let b = CGFloat(rgba[2]) / 255.0
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        isCardPressed = true
        updateCardInteractionAppearance()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        isCardPressed = false
        updateCardInteractionAppearance()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        isCardPressed = false
        updateCardInteractionAppearance()
    }

    @objc private func handleCardHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isCardHovered else { return }
        isCardHovered = hovered
        updateCardInteractionAppearance()
    }

    @objc private func handleChevronHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isChevronHovered else { return }
        isChevronHovered = hovered
        // V116 (#9): Instant, animation-free blue tint only.
        refreshChevronAppearance()
    }

    private func updateCardInteractionAppearance() {
        let scale: CGFloat = isCardPressed ? 0.96 : (isCardHovered ? 1.025 : 1.0)
        let dark = traitCollection.userInterfaceStyle == .dark
        let baseShadow: Float = dark ? 0.36 : 0.20
        let targetShadow: Float = isCardHovered ? (dark ? 0.48 : 0.30) : baseShadow
        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            usingSpringWithDamping: 0.80,
            initialSpringVelocity: 0.18,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.shadowContainer.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.activeBorderView.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.shadowContainer.layer.shadowOpacity = targetShadow
        }
    }

    private func updateBorderState(animated: Bool) {
        let showBorder = isActivePage && !isMultiSelectMode
        pageNumberLabel.textColor = showBorder ? Self.activeDarkGreen : AppTheme.muted
        if showBorder {
            activeBorderView.isHidden = false
        }
        let apply = {
            self.activeBorderView.alpha = showBorder ? 1 : 0
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply) { _ in
                if !showBorder { self.activeBorderView.isHidden = true }
            }
        } else {
            apply()
            activeBorderView.isHidden = !showBorder
        }
    }

    private func updateSelectionBadgeState(animated: Bool) {
        selectBadge.isChecked = isMultiSelected
        let selecting = isMultiSelectMode
        bookmarkButton.isUserInteractionEnabled = !selecting
        if selecting {
            selectBadge.isHidden = false
            if animated {
                selectBadge.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)
            }
        } else {
            menuChevronButton.isHidden = false
        }
        let apply = {
            self.selectBadge.alpha = selecting ? 1 : 0
            self.selectBadge.transform = selecting ? .identity : CGAffineTransform(scaleX: 0.65, y: 0.65)
            self.menuChevronButton.alpha = selecting ? 0 : 1
        }
        if animated {
            UIView.animate(
                withDuration: 0.26,
                delay: 0,
                usingSpringWithDamping: 0.82,
                initialSpringVelocity: 0.18,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply
            ) { _ in
                if !selecting {
                    self.selectBadge.isHidden = true
                    self.selectBadge.transform = .identity
                } else {
                    self.menuChevronButton.isHidden = true
                }
            }
        } else {
            apply()
            selectBadge.isHidden = !selecting
            selectBadge.transform = .identity
            menuChevronButton.isHidden = selecting
        }
        updateBorderState(animated: animated)
    }

    /// V116 (#9): Arrow stays chrome-free; it only tints blue while hovered or pressed.
    private func refreshChevronAppearance() {
        let active = isChevronHovered || isChevronPressed
        menuChevronButton.tintColor = active ? .systemBlue : AppTheme.muted
        menuChevronButton.backgroundColor = .clear
    }

    @objc private func chevronTapped() {
        onRequestMenu?(pageIndex, self, menuChevronButton)
    }

    @objc private func chevronTouchDown() {
        isChevronPressed = true
        refreshChevronAppearance()
    }

    @objc private func chevronTouchUp() {
        isChevronPressed = false
        refreshChevronAppearance()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let v = touch.view, v.isDescendant(of: bookmarkButton) || v.isDescendant(of: menuChevronButton) {
            return false
        }
        return true
    }

    @objc private func cardTapped() {
        onTap?(pageIndex)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let footerH: CGFloat = w < 100 ? 22 : 24
        let borderGap: CGFloat = 3.5
        // Fixed invisible A5-ratio container box; every page fits centered to its edges.
        let a5Box = CGRect(
            x: borderGap,
            y: borderGap,
            width: max(20, w - borderGap * 2),
            height: max(20, h - footerH - borderGap * 2))

        // True page aspect ratio centered & fitted up to the edges of `a5Box`
        let fitW: CGFloat
        let fitH: CGFloat
        if a5Box.width * aspectRatio <= a5Box.height {
            fitW = a5Box.width
            fitH = round(fitW * aspectRatio)
        } else {
            fitH = a5Box.height
            fitW = round(fitH / aspectRatio)
        }
        let thumbRect = CGRect(
            x: round(a5Box.midX - fitW * 0.5),
            y: round(a5Box.midY - fitH * 0.5),
            width: fitW,
            height: fitH)

        shadowContainer.bounds = CGRect(origin: .zero, size: thumbRect.size)
        shadowContainer.center = CGPoint(x: thumbRect.midX, y: thumbRect.midY)
        thumbnailImageView.frame = shadowContainer.bounds
        shadowContainer.layer.shadowPath = UIBezierPath(rect: shadowContainer.bounds).cgPath

        // Dark green border sits cleanly around the preview with a little spacing/gap!
        let borderRect = thumbRect.insetBy(dx: -borderGap, dy: -borderGap)
        activeBorderView.bounds = CGRect(origin: .zero, size: borderRect.size)
        activeBorderView.center = CGPoint(x: borderRect.midX, y: borderRect.midY)

        // Top-right bookmark button anchored inside the A5 slot (no hover/press animation).
        let bmSide: CGFloat = w < 100 ? 27 : 31
        let bmInset: CGFloat = 2
        bookmarkButton.frame = CGRect(
            x: round(a5Box.maxX - bmSide - bmInset),
            y: round(a5Box.minY + bmInset),
            width: bmSide,
            height: bmSide
        )
        let bmPad: CGFloat = w < 100 ? 2.5 : 3.0
        bookmarkIconView.frame = bookmarkButton.bounds.insetBy(dx: bmPad, dy: bmPad)
        refreshBookmarkIcon()

        // V110 (#6): Larger green selection circle positioned cleanly HIGHER inside the paper preview,
        // consistent with MoreTemplates browse & edit cards!
        let badgeSide: CGFloat = w < 100 ? 24 : 30
        let insetFromBottom: CGFloat = w < 100 ? 6 : 9
        let badgeY = round(max(thumbRect.minY + 4, thumbRect.maxY - badgeSide - insetFromBottom))
        selectBadge.bounds = CGRect(origin: .zero, size: CGSize(width: badgeSide, height: badgeSide))
        selectBadge.center = CGPoint(x: round(thumbRect.midX), y: badgeY + badgeSide * 0.5)

        // Page number, optional tiny outline title, & downward chevron sit cleanly underneath the A5 frame
        let footerY = a5Box.maxY + borderGap
        let chevronW: CGFloat = 26
        let chevRect = CGRect(
            x: a5Box.maxX - chevronW + 4,
            y: footerY - 2,
            width: chevronW,
            height: footerH + 4)
        menuChevronButton.bounds = CGRect(origin: .zero, size: chevRect.size)
        menuChevronButton.center = CGPoint(x: chevRect.midX, y: chevRect.midY)

        if outlineLabel.isHidden {
            pageNumberLabel.frame = CGRect(
                x: a5Box.minX,
                y: footerY,
                width: max(20, a5Box.width - chevronW - 2),
                height: footerH)
        } else {
            let numW = min(max(12, ceil(pageNumberLabel.sizeThatFits(CGSize(width: 60, height: footerH)).width)),
                           max(12, a5Box.width - chevronW - 6))
            pageNumberLabel.frame = CGRect(x: a5Box.minX, y: footerY, width: numW, height: footerH)
            let outlineX = pageNumberLabel.frame.maxX + 4
            let outlineMaxX = chevRect.minX - 2
            let outlineW = outlineMaxX - outlineX
            outlineLabel.font = AppTheme.futuraMedium(w < 100 ? 8.5 : 9.5)
            outlineLabel.frame = outlineW > 8
                ? CGRect(x: outlineX, y: footerY + 0.5, width: outlineW, height: footerH)
                : .zero
        }
    }
}

// MARK: - End-of-Sidebar Dashed Add-Page Tile (Matching ImagePickerGridView PhotoLibraryTileCell)

private final class SidebarAddPageTileView: UIControl {
    var wasPressedByPencil = false
    var onTap: ((SidebarAddPageTileView) -> Void)?

    private let dashedBorder = CAShapeLayer()
    private let iconView = UIImageView()
    private var isHovered = false
    private let cornerRadius: CGFloat = 3.5

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.cornerRadius = cornerRadius
        clipsToBounds = false

        dashedBorder.fillColor = UIColor.clear.cgColor
        dashedBorder.lineWidth = 1.6
        dashedBorder.lineDashPattern = [5, 4]
        dashedBorder.lineCap = .round
        layer.addSublayer(dashedBorder)

        iconView.image = UIImage(named: "B03ImageGreen", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal) ??
            UIImage(systemName: "photo.on.rectangle.angled",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium))
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = AppTheme.ink.withAlphaComponent(0.82)
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        accessibilityLabel = "Seite hinzufügen"
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateInteractionScale()
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isHovered else { return }
        isHovered = hovered
        layer.zPosition = hovered ? 12 : 0
        updateInteractionScale()
    }

    private func updateInteractionScale() {
        let scale: CGFloat = isHighlighted ? 0.94 : (isHovered ? 1.05 : 1.0)
        let pressedBg = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.18)
                : UIColor.black.withAlphaComponent(0.14)
        }
        let targetBg: UIColor = isHighlighted ? pressedBg : .clear
        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            usingSpringWithDamping: 0.78,
            initialSpringVelocity: 0.35,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.backgroundColor = targetBg
            self.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    @objc private func handleTap() {
        onTap?(self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = max(1, cornerRadius - 1)
        let inset = bounds.insetBy(dx: 1.2, dy: 1.2)
        dashedBorder.frame = bounds
        dashedBorder.path = UIBezierPath(roundedRect: inset, cornerRadius: r).cgPath
        dashedBorder.strokeColor = AppTheme.ink.withAlphaComponent(0.38).cgColor
        let iconSide = min(40, max(24, min(bounds.width, bounds.height) * 0.42))
        iconView.frame = CGRect(
            x: round((bounds.width - iconSide) * 0.5),
            y: round((bounds.height - iconSide) * 0.5),
            width: iconSide,
            height: iconSide)
    }
}

private final class OutlineRowView: UIView, UIGestureRecognizerDelegate {
    var onSelect: (() -> Void)?
    var pageID: UUID?
    var pageRevision: UInt64 = 0

    private let activeHighlightView = UIView()
    private let thumbShadowWrap = UIView()
    private let thumbImageView = UIImageView()
    private let titleLabel = UILabel()
    private let pageLabel = UILabel()
    private let menuButton = UIButton(type: .system)
    private let hairline = UIView()
    private var aspectRatio: CGFloat = 1.414
    private var isHovered = false
    private var isPressedDown = false
    private var isFlashingTap = false
    private var flashEpoch: UInt64 = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        activeHighlightView.layer.cornerRadius = 10
        activeHighlightView.layer.cornerCurve = .continuous
        activeHighlightView.backgroundColor = AppTheme.penSelection.withAlphaComponent(0.18)
        activeHighlightView.isUserInteractionEnabled = false
        activeHighlightView.isHidden = true
        activeHighlightView.alpha = 0
        addSubview(activeHighlightView)

        thumbShadowWrap.isUserInteractionEnabled = false
        thumbShadowWrap.backgroundColor = .clear
        thumbShadowWrap.layer.shadowColor = UIColor.black.cgColor
        thumbShadowWrap.layer.shadowOpacity = 0.14
        thumbShadowWrap.layer.shadowRadius = 3
        thumbShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(thumbShadowWrap)

        thumbImageView.backgroundColor = .white
        thumbImageView.contentMode = .scaleAspectFill
        thumbImageView.clipsToBounds = true
        thumbImageView.layer.cornerRadius = 4
        thumbImageView.layer.cornerCurve = .continuous
        thumbImageView.layer.borderWidth = 0.5
        thumbImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        thumbShadowWrap.addSubview(thumbImageView)

        titleLabel.font = AppTheme.futuraDemi(14.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        addSubview(titleLabel)

        pageLabel.font = AppTheme.futuraMedium(12.5)
        pageLabel.textColor = AppTheme.muted
        pageLabel.textAlignment = .right
        addSubview(pageLabel)

        let cfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        menuButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: cfg), for: .normal)
        menuButton.tintColor = AppTheme.muted
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.accessibilityLabel = "Gliederungspunkt bearbeiten"
        addSubview(menuButton)

        hairline.backgroundColor = AppTheme.border
        addSubview(hairline)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            flashEpoch &+= 1
            isHovered = false
            isPressedDown = false
            isFlashingTap = false
            activeHighlightView.layer.removeAllAnimations()
            activeHighlightView.alpha = 0
            activeHighlightView.isHidden = true
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer {
            let pt = gestureRecognizer.location(in: self)
            if menuButton.frame.insetBy(dx: -8, dy: -8).contains(pt) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            if !isHovered {
                isHovered = true
                updateHighlightState(animated: true)
            }
        case .ended, .cancelled, .failed:
            if isHovered {
                isHovered = false
                updateHighlightState(animated: true)
            }
        default:
            break
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if let pt = touches.first?.location(in: self),
           menuButton.frame.insetBy(dx: -8, dy: -8).contains(pt) {
            return
        }
        flashEpoch &+= 1
        isHovered = false
        isFlashingTap = false
        isPressedDown = true
        activeHighlightView.layer.removeAllAnimations()
        updateHighlightState(animated: false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        isHovered = false
        if isPressedDown {
            isPressedDown = false
            flashTapHighlight()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        isHovered = false
        if isPressedDown {
            isPressedDown = false
            updateHighlightState(animated: true)
        }
    }

    private func updateHighlightState(animated: Bool) {
        guard !isFlashingTap else { return }
        let show = isPressedDown || isHovered
        let targetBg: UIColor = isPressedDown
            ? AppTheme.penSelection.withAlphaComponent(0.22)
            : AppTheme.hover.withAlphaComponent(0.82)
        if show {
            activeHighlightView.backgroundColor = targetBg
            activeHighlightView.isHidden = false
        }
        let apply = {
            self.activeHighlightView.alpha = show ? 1 : 0
        }
        let finish: (Bool) -> Void = { _ in
            if !show && !self.isFlashingTap && !self.isHovered && !self.isPressedDown {
                self.activeHighlightView.isHidden = true
            }
        }
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply, completion: finish)
        } else {
            apply()
            finish(true)
        }
    }

    func configure(pageID: UUID?, pageRevision: UInt64, aspectRatio: CGFloat,
                   title: String, pageText: String, menu: UIMenu) {
        let sameRowPage = (self.pageID != nil && self.pageID == pageID)
        if self.pageID != pageID || self.pageRevision != pageRevision {
            thumbImageView.image = nil
        }
        if !sameRowPage {
            flashEpoch &+= 1
            isHovered = false
            isPressedDown = false
            isFlashingTap = false
            activeHighlightView.layer.removeAllAnimations()
            activeHighlightView.alpha = 0
            activeHighlightView.isHidden = true
        } else {
            isHovered = false
        }
        self.pageID = pageID
        self.pageRevision = pageRevision
        self.aspectRatio = max(0.35, min(2.8, aspectRatio))
        titleLabel.text = title
        titleLabel.textColor = AppTheme.ink
        pageLabel.text = pageText
        pageLabel.textColor = AppTheme.muted
        menuButton.tintColor = AppTheme.muted
        menuButton.menu = menu
        setNeedsLayout()
    }

    func setThumbnailImage(_ image: UIImage?, aspectRatio: CGFloat) {
        self.aspectRatio = max(0.35, min(2.8, aspectRatio))
        thumbImageView.image = image
        setNeedsLayout()
    }

    func flashTapHighlight() {
        isHovered = false
        isPressedDown = false
        // If `touchesEnded` just started the single fade for this tap, don't spike back to alpha 1.
        if isFlashingTap { return }
        flashEpoch &+= 1
        let epoch = flashEpoch
        isFlashingTap = true
        activeHighlightView.layer.removeAllAnimations()
        activeHighlightView.backgroundColor = AppTheme.penSelection.withAlphaComponent(0.22)
        activeHighlightView.isHidden = false
        activeHighlightView.alpha = 1
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.activeHighlightView.alpha = 0
        } completion: { [weak self] _ in
            guard let self, self.flashEpoch == epoch else { return }
            self.isFlashingTap = false
            self.isHovered = false
            if !self.isPressedDown {
                self.activeHighlightView.isHidden = true
            } else {
                self.updateHighlightState(animated: false)
            }
        }
    }

    func requiredHeight(forWidth width: CGFloat) -> CGFloat {
        let thumbBoxW: CGFloat = 34
        let menuW: CGFloat = 28
        let pageW: CGFloat = 46
        let titleX: CGFloat = 14 + thumbBoxW + 10
        let titleAvailW = max(40, width - titleX - 8 - pageW - 4 - menuW - 10)
        let measured = (titleLabel.text as NSString?)?.boundingRect(
            with: CGSize(width: titleAvailW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: titleLabel.font ?? AppTheme.futuraDemi(14.5)],
            context: nil
        ).height ?? 20
        return max(56, ceil(measured) + 22)
    }

    @objc private func handleTap() {
        onSelect?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        activeHighlightView.frame = CGRect(x: 8, y: 2, width: max(0, w - 16), height: max(0, h - 4))
        let thumbBox = CGRect(x: 14, y: (h - 44) * 0.5, width: 34, height: 44)
        let ar = aspectRatio
        var tw = thumbBox.width
        var th = tw * ar
        if th > thumbBox.height {
            th = thumbBox.height
            tw = th / ar
        }
        let tFrame = CGRect(
            x: thumbBox.midX - tw * 0.5,
            y: thumbBox.midY - th * 0.5,
            width: tw,
            height: th)
        thumbShadowWrap.frame = tFrame
        thumbImageView.frame = thumbShadowWrap.bounds
        thumbShadowWrap.layer.shadowPath = UIBezierPath(roundedRect: thumbShadowWrap.bounds, cornerRadius: 4).cgPath

        let menuW: CGFloat = 28
        let pageW: CGFloat = 46
        menuButton.frame = CGRect(x: w - 10 - menuW, y: (h - 28) * 0.5, width: menuW, height: 28)
        pageLabel.frame = CGRect(x: menuButton.frame.minX - pageW - 4, y: 0, width: pageW, height: h)
        let titleX = thumbBox.maxX + 10
        titleLabel.frame = CGRect(x: titleX, y: 8, width: max(40, pageLabel.frame.minX - titleX - 8), height: max(20, h - 16))
        hairline.frame = CGRect(x: 16, y: h - 0.5, width: max(0, w - 32), height: 0.5)
    }
}
