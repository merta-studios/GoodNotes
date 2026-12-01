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
final class PagesSidebarView: UIView, UIGestureRecognizerDelegate {
    var onClose: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectPage: ((Int) -> Void)?
    var onDeletePage: ((Int) -> Void)?
    var onMovePage: ((Int, Int) -> Void)?
    /// Fires whenever the user switches `"Darstellung"` (`Klein` / `Groß` / `Fenster`).
    var onDisplayModeChanged: ((PagesDisplayMode) -> Void)?
    /// Optional legacy callbacks kept for compatibility.
    var onAddPageAtEnd: (() -> Void)?
    var onAddPageRelative: ((Int, PageInsertPosition) -> Void)?
    var onDuplicatePage: ((Int) -> Void)?
    /// V118: Toggle the page bookmark. `fromMenu == true` means the "…" menu row ("Favorit")
    /// was used, `false` the card's own bookmark button ("Lesezeichen") — the two surfaces use
    /// the app's different wording, so the host needs to know which one fired.
    var onToggleBookmark: ((Int, Bool) -> Void)?
    /// V117 (#9): The dashed "add page" end tile opens the page-add menu.
    var onRequestAddPageMenu: ((UIView, Int) -> Void)?
    var onRotatePage: ((Int, PageRotationDirection) -> Void)?
    var onChangeTemplate: ((Int) -> Void)?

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
        displayButton.suppressMenu = locked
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

    private enum FilterMode: String {
        case allPages
        case bookmarksOnly

        var title: String {
            switch self {
            case .allPages: return "Alle Seiten"
            case .bookmarksOnly: return "Lesezeichen"
            }
        }
    }

    private struct PageSummary {
        let index: Int
        let revision: UInt64
        let template: PageTemplateDescriptor
        let strokes: [InkStroke]
        let isBookmarked: Bool
    }

    private struct ThumbCacheKey: Hashable {
        let index: Int
        let revision: UInt64
        let aspectKey: Int
        let widthBucket: Int
    }

    // Data & Thumbnail Cache
    private var pageSummaries: [PageSummary] = []
    private var activePageIndex: Int = 0
    private var filterMode: FilterMode = .allPages
    private var isMultiSelectMode: Bool = false
    private var selectedPageIndices: Set<Int> = []
    private var thumbCache: [ThumbCacheKey: UIImage] = [:]
    private var inFlightKeys: Set<ThumbCacheKey> = []
    private let renderQueue = DispatchQueue(
        label: "de.mertastudios.goodnotes.sidebarthumbs.v109",
        qos: .userInitiated)

    // Header (Normal Mode)
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let sectionSegmented = UISegmentedControl(items: ["Seiten", "Gliederung"])

    // 3 Equal-Width Green Buttons ("Alle Seiten", "Darstellung", "Auswählen")
    private let controlsRow = UIView()
    private let filterButton = GreenSidebarPillButton(title: "Alle Seiten", showsArrow: true)
    private let displayButton = GreenSidebarPillButton(title: "Darstellung", showsArrow: true)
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
    private let outlineEmptyLabel = UILabel()
    private var lastRenderedSegmentIndex: Int = 0

    // Scrollable Page Grid + Empty/Outline Views
    private let gridScrollView = ButtonScrollView()
    private var cardViews: [SidebarPageCardView] = []
    private let emptyStateLabel = UILabel()

    // Long-Press Drag-and-Drop State (PenPaletteViewController-style live empty gap)
    private var longPressRecognizer: UILongPressGestureRecognizer!
    private var dragOriginIndex: Int?
    private var dragCurrentIndex: Int?
    private var draggingCard: SidebarPageCardView?
    private var dragGhostView: UIView?
    private var dragTouchOffset: CGPoint = .zero
    private var dragAutoScrollLink: CADisplayLink?
    private var dragLastSelfY: CGFloat = 0
    private var cardFramesCache: [CGRect] = []
    /// V117 (#9): Indices actually shown (all pages, or only bookmarked ones when filtered).
    private var visiblePageIndices: [Int] = []
    /// V117 (#9): Dashed "+" end tile after the last visible page.
    private let endTileButton = UIButton(type: .custom)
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

        // 3 Equal-Width Green Buttons
        controlsRow.backgroundColor = .clear
        addSubview(controlsRow)

        filterButton.showsMenuAsPrimaryAction = true
        filterButton.menu = buildFilterMenu()
        controlsRow.addSubview(filterButton)

        displayButton.showsMenuAsPrimaryAction = true
        displayButton.menu = buildDisplayMenu()
        controlsRow.addSubview(displayButton)

        selectButton.addTarget(self, action: #selector(enterMultiSelectTapped), for: .touchUpInside)
        controlsRow.addSubview(selectButton)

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
        multiSelectActionsScroll.isHidden = true
        addSubview(multiSelectActionsScroll)

        let placeholderSpecs: [(symbol: String, title: String)] = [
            ("wand.and.stars", "Aktion 1"),
            ("wand.and.stars", "Aktion 2"),
            ("wand.and.stars", "Aktion 3"),
            ("wand.and.stars", "Aktion 4")
        ]
        for (idx, spec) in placeholderSpecs.enumerated() {
            let btn = MultiSelectPlaceholderActionButton(symbolName: spec.symbol, title: spec.title)
            btn.tag = idx
            btn.addTarget(self, action: #selector(placeholderActionTapped(_:)), for: .touchUpInside)
            multiSelectActionsScroll.addSubview(btn)
            multiSelectActionButtons.append(btn)
        }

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

        // Scrollable Grid Container inside `pagesBodyContainer`
        gridScrollView.backgroundColor = .clear
        gridScrollView.alwaysBounceVertical = true
        gridScrollView.showsVerticalScrollIndicator = true
        gridScrollView.delaysContentTouches = true
        gridScrollView.canCancelContentTouches = true
        pagesBodyContainer.addSubview(gridScrollView)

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

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.headerDivider.backgroundColor = AppTheme.border
            self.rightDivider.backgroundColor = AppTheme.border
            self.backgroundColor = AppTheme.surface
        }

        updateModeVisibility()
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
        filterButton.menu = buildFilterMenu()
        displayButton.menu = buildDisplayMenu()
        pendingCenterPageIndex = mostVisiblePageIndex
        updateModeVisibility()
        setNeedsLayout()
        layoutIfNeeded()
        centerPage(at: mostVisiblePageIndex, animated: false)
    }

    func update(pages: [NotebookPage], revisions: [UInt64], activeIndex: Int, scrollToActive: Bool = false) {
        let clampedActive = pages.isEmpty ? 0 : max(0, min(pages.count - 1, activeIndex))
        let countChanged = pages.count != pageSummaries.count
        var nextSummaries: [PageSummary] = []
        nextSummaries.reserveCapacity(pages.count)
        for i in pages.indices {
            let rev = revisions.indices.contains(i) ? revisions[i] : 0
            nextSummaries.append(PageSummary(
                index: i,
                revision: rev,
                template: pages[i].template,
                strokes: pages[i].strokes,
                isBookmarked: pages[i].isBookmarked))
        }
        pageSummaries = nextSummaries
        activePageIndex = clampedActive
        selectedPageIndices = selectedPageIndices.filter { $0 >= 0 && $0 < pages.count }
        refreshVisiblePageIndices()

        if draggingCard == nil {
            // V117 (#9): remember which page was in view BEFORE the grid is rebuilt so a view
            // or filter change keeps that page centred instead of scrolling back to the top.
            let anchorPage = pendingCenterPageIndex ?? currentlyCentredPageIndex()
            if countChanged || cardViews.count != pages.count ||
                cardViews.count != visiblePageIndices.count {
                rebuildCards()
                if let anchorPage {
                    layoutIfNeeded()
                    centerPage(at: anchorPage, animated: false)
                }
            } else {
                refreshAllCards()
            }
            updateSelectAllButtonTitle()
            setNeedsLayout()
            if let centerIdx = pendingCenterPageIndex {
                pendingCenterPageIndex = nil
                layoutIfNeeded()
                centerPage(at: centerIdx, animated: false)
            } else if scrollToActive {
                layoutIfNeeded()
                centerPage(at: clampedActive, animated: false)
            }
        }
    }

    func invalidateAllThumbnails() {
        thumbCache.removeAll()
        inFlightKeys.removeAll()
        refreshAllCards()
    }

    /// Centres the card of PAGE `pageIndex` — mapped through `visiblePageIndices` so it also
    /// works while the "Lesezeichen" filter hides pages.
    func centerPage(at pageIndex: Int, animated: Bool) {
        guard let slot = visiblePageIndices.firstIndex(of: pageIndex) else { return }
        centerPageCard(at: slot, animated: animated)
    }

    /// Centres the card in the given SLOT (`cardViews` / `cardFramesCache` index).
    func centerPageCard(at index: Int, animated: Bool) {
        let slot = index
        guard cardViews.indices.contains(slot),
              cardFramesCache.indices.contains(slot),
              gridScrollView.bounds.height > 1 else { return }
        let frame = cardFramesCache[slot]
        let viewH = gridScrollView.bounds.height
        let contentH = gridScrollView.contentSize.height
        let maxOffsetY = max(0, contentH - viewH)
        let targetY = min(maxOffsetY, max(0, frame.midY - viewH * 0.5))
        gridScrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: animated)
    }

    // MARK: - Menus & Mode State

    private func updatePresentationChrome() {
        rightDivider.isHidden = isSheetPresentation || isWindowPresentation
        layer.shadowOpacity = (isSheetPresentation || isWindowPresentation) ? 0 : 0.08
        // V117 (#9) fix: the staggered fade-in made "Darstellung" show up visibly late in the
        // windowed sidebar — it is now simply there with the other two pills. There is no
        // scheduling state to get stuck in any more either.
        displayButtonAppearScheduled = false
        displayButton.alpha = sidebarControlsLocked ? 0.38 : 1
    }
    private var displayButtonAppearScheduled = false

    private func buildFilterMenu() -> UIMenu {
        let allAction = UIAction(
            title: FilterMode.allPages.title,
            state: filterMode == .allPages ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.filterMode = .allPages
            self.filterButton.menu = self.buildFilterMenu()
            self.filterButton.setTitleText(FilterMode.allPages.title)
            self.rebuildCards()
            self.updateModeVisibility()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        let bookmarkAction = UIAction(
            title: FilterMode.bookmarksOnly.title,
            state: filterMode == .bookmarksOnly ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.filterMode = .bookmarksOnly
            self.filterButton.menu = self.buildFilterMenu()
            self.filterButton.setTitleText(FilterMode.bookmarksOnly.title)
            self.rebuildCards()
            self.updateModeVisibility()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        return UIMenu(children: [allAction, bookmarkAction])
    }

    private func buildDisplayMenu() -> UIMenu {
        let actions = PagesDisplayMode.allCases.map { mode in
            UIAction(
                title: mode.title,
                state: displayMode == mode ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                guard self.displayMode != mode else { return }
                self.displayMode = mode
                PagesDisplayMode.persisted = mode
                self.displayButton.menu = self.buildDisplayMenu()
                self.onDisplayModeChanged?(mode)
                // V117 (#9): keep the page the user was looking at exactly where it was.
                let anchor = self.currentlyCentredPageIndex() ?? self.activePageIndex
                self.refreshAllCards()
                self.setNeedsLayout()
                self.layoutIfNeeded()
                self.centerPage(at: anchor, animated: false)
            }
        }
        return UIMenu(children: actions)
    }

    private func updateModeVisibility() {
        let isOutline = (sectionSegmented.selectedSegmentIndex == 1)
        let selecting = isMultiSelectMode && !isOutline

        titleLabel.text = isOutline ? "Gliederung" : "Seiten"
        titleLabel.isHidden = selecting
        titleLabel.alpha = selecting ? 0 : 1
        titleLabel.transform = .identity
        closeButton.isHidden = selecting
        closeButton.alpha = selecting ? 0 : 1
        closeButton.transform = .identity
        sectionSegmented.isHidden = selecting
        sectionSegmented.alpha = selecting ? 0 : 1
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

        // V117 (#9): "Nur Lesezeichen" filters the grid, it does not hide it — the empty
        // message only appears when there really is no bookmarked page.
        if filterMode == .bookmarksOnly && visiblePageIndices.isEmpty {
            gridScrollView.isHidden = true
            emptyStateLabel.text = "Keine Lesezeichen vorhanden."
            emptyStateLabel.isHidden = false
        } else {
            gridScrollView.isHidden = false
            emptyStateLabel.isHidden = true
        }

        // V117 (#9) fix: cards are SLOTS — `i` is a position in `cardViews`, never a page index.
        // Using it raw marked the wrong pages active/selected as soon as the bookmark filter
        // (or any other subset) showed fewer cards than pages.
        for (slot, card) in cardViews.enumerated() {
            guard visiblePageIndices.indices.contains(slot) else { continue }
            let pageIndex = visiblePageIndices[slot]
            card.setMultiSelectMode(selecting, animated: false)
            card.isMultiSelected = selectedPageIndices.contains(pageIndex)
            card.isActivePage = (pageIndex == activePageIndex)
        }
        updateSelectAllButtonTitle()
    }

    private func updateSelectAllButtonTitle() {
        let allSelected = !pageSummaries.isEmpty && selectedPageIndices.count >= pageSummaries.count
        selectAllGlassButton.setTitleText(allSelected ? "Alle abwählen" : "Alle auswählen")
    }

    // MARK: - Cards Management & Async Live Thumbnails

    /// V117 (#9): Which pages the grid currently shows — all pages, or only the bookmarked
    /// ones while the "Nur Lesezeichen" filter is active.
    private func refreshVisiblePageIndices() {
        if filterMode == .bookmarksOnly {
            visiblePageIndices = pageSummaries.indices.filter { pageSummaries[$0].isBookmarked }
        } else {
            visiblePageIndices = Array(pageSummaries.indices)
        }
    }

    private func rebuildCards() {
        refreshVisiblePageIndices()
        for c in cardViews { c.removeFromSuperview() }
        cardViews.removeAll()
        for index in visiblePageIndices {
            let card = SidebarPageCardView(frame: .zero)
            card.pageIndex = index
            card.onTap = { [weak self] tappedIdx in
                self?.handleCardTapped(at: tappedIdx)
            }
            card.onRequestDelete = { [weak self] delIdx in
                self?.confirmAndDeletePage(at: delIdx)
            }
            card.onRequestDuplicate = { [weak self] dupIdx in
                self?.requestDuplicatePage(at: dupIdx)
            }
            card.onRequestPageMenu = { [weak self] idx, source in
                self?.toggleCustomPageMenu(for: idx, from: source)
            }
            card.onToggleBookmark = { [weak self] idx, fromMenu in
                // V118 fix: do NOT flip our own copy here. The host toggles the page and calls
                // `update(pages:revisions:activeIndex:)` synchronously, which is the single
                // source of truth. Flipping locally afterwards made every second tap show the
                // OLD state again ("clicking alternately re-enables it").
                self?.onToggleBookmark?(idx, fromMenu)
            }
            gridScrollView.addSubview(card)
            cardViews.append(card)
        }
        gridScrollView.addSubview(endTileButton)
        refreshAllCards()
        layoutGridCards()
    }

    /// V116 (#9): Duplicate directly from the card menu, then slide to the copy just
    /// like a freshly added page (the host performs the actual duplication + jump).
    private func requestDuplicatePage(at index: Int) {
        guard pageSummaries.indices.contains(index) else { return }
        onDuplicatePage?(index)
    }

    private func refreshAllCards() {
        if visiblePageIndices.isEmpty && !pageSummaries.isEmpty {
            refreshVisiblePageIndices()
        }
        let canDelete = pageSummaries.count > 1
        let selecting = isMultiSelectMode && sectionSegmented.selectedSegmentIndex == 0
        for (slot, card) in cardViews.enumerated() {
            guard visiblePageIndices.indices.contains(slot) else { continue }
            let pageIndex = visiblePageIndices[slot]
            guard pageSummaries.indices.contains(pageIndex) else { continue }
            let summary = pageSummaries[pageIndex]
            card.pageIndex = pageIndex
            card.paperBackgroundColor = summary.template.resolvedPaperUIColor
            card.configure(
                pageNumber: pageIndex + 1,
                aspectRatio: summary.template.aspectRatio,
                isActive: pageIndex == activePageIndex,
                isMultiSelect: selecting,
                isSelected: selectedPageIndices.contains(pageIndex),
                canDelete: canDelete,
                isBookmarked: summary.isBookmarked,
                showsBookmarkButton: !selecting && sectionSegmented.selectedSegmentIndex == 0)
            loadThumbnail(for: summary, into: card)
        }
        updateEndTileAppearance(selecting: selecting)
    }

    /// V117 (#9): Unfilled tile, dark-green DASHED border, plus sign — opens the
    /// "Seite hinzufügen" menu without the three swipe pages.
    private func updateEndTileAppearance(selecting: Bool) {
        endTileButton.isHidden = selecting
        endTileButton.backgroundColor = .clear
        endTileButton.layer.cornerRadius = 3
        endTileButton.layer.borderWidth = 1.8
        endTileButton.layer.borderColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.20, green: 0.54, blue: 0.32, alpha: 1)
                : UIColor(red: 0.11, green: 0.38, blue: 0.21, alpha: 1)
        }.cgColor
        let dash: [NSNumber] = [5.5, 4.0]
        let dashed = CAShapeLayer()
        dashed.name = "endTileDash"
        dashed.strokeColor = endTileButton.layer.borderColor
        dashed.lineWidth = 1.8
        dashed.lineDashPattern = dash
        dashed.fillColor = nil
        endTileButton.layer.borderWidth = 0
        endTileButton.layer.sublayers?.filter { $0.name == "endTileDash" }.forEach { $0.removeFromSuperlayer() }
        endTileButton.layer.addSublayer(dashed)
        if endTileButton.image(for: .normal) == nil {
            let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .light)
            endTileButton.setImage(UIImage(systemName: "plus", withConfiguration: cfg), for: .normal)
            endTileButton.tintColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.20, green: 0.54, blue: 0.32, alpha: 1)
                    : UIColor(red: 0.11, green: 0.38, blue: 0.21, alpha: 1)
            }
            endTileButton.addTarget(self, action: #selector(endTileTapped), for: .touchUpInside)
        }
        endTileButton.setNeedsLayout()
    }

    // MARK: - V117 (#9): Custom page options menu (never Apple's system menu)

    /// V117 (#9): Fires for taps anywhere EXCEPT the rectangular `ignoreRect` (the chevron that
    /// opened the menu). Using a plain recogniser here made the chevron close and instantly
    /// re-open the menu on the same tap.
    final class SidebarOutsideTapRecognizer: UITapGestureRecognizer {
        var ignoreRect: CGRect = .null
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            guard let touch = touches.first, let view else { return }
            if !ignoreRect.isNull, ignoreRect.contains(touch.location(in: view)) {
                state = .failed
            }
        }
    }

    private var customPageMenu: UIView?
    private var customPageMenuPageIndex: Int?

    private func showCustomPageMenu(for index: Int, from source: UIView) {
        dismissCustomPageMenu()
        guard let host = superview else { return }
        let sourceRect = host.convert(source.bounds, from: source)
        let entries: [(title: String, iconName: String, destructive: Bool, action: () -> Void)] = [
            ("Duplizieren", "B01Duplicate", false, { [weak self] in self?.onDuplicatePage?(index) }),
            (pageSummaries.indices.contains(index) && pageSummaries[index].isBookmarked
                ? "Von Favoriten entfernen" : "Zu Favoriten hinzufügen",
             pageSummaries.indices.contains(index) && pageSummaries[index].isBookmarked
                ? "B01BookmarkRemoveRed" : "B01BookmarkGreen",
             false,
             { [weak self] in
                  self?.dismissCustomPageMenu()
                  self?.onToggleBookmark?(index, true)
             }),
            ("In den Papierkorb", "B01Delete", true, { [weak self] in
                self?.confirmAndDeletePage(at: index)
            })
        ]
        let menuW: CGFloat = 236
        let rowH: CGFloat = 42
        let menuH = rowH * CGFloat(entries.count) + 12
        let menu = UIView()
        menu.backgroundColor = AppTheme.surface
        menu.layer.cornerRadius = 14
        menu.layer.cornerCurve = .continuous
        menu.layer.shadowColor = UIColor.black.cgColor
        menu.layer.shadowOpacity = 0.22
        menu.layer.shadowRadius = 16
        menu.layer.shadowOffset = CGSize(width: 0, height: 8)
        menu.frame = CGRect(x: min(max(8, sourceRect.maxX - menuW),
                                   host.bounds.width - menuW - 8),
                            y: sourceRect.maxY + 6,
                            width: menuW, height: menuH)
        if menu.frame.maxY > host.bounds.height - 8 {
            menu.frame.origin.y = max(8, sourceRect.minY - menuH - 6)
        }
        for (i, entry) in entries.enumerated() {
            let row = UIButton(type: .system)
            row.frame = CGRect(x: 0, y: 6 + CGFloat(i) * rowH, width: menuW, height: rowH)
            row.tag = 200 + i
            var config = UIButton.Configuration.plain()
            var title = AttributedString(entry.title)
            title.font = AppTheme.futuraMedium(14.5)
            config.attributedTitle = title
            config.baseForegroundColor = entry.destructive ? .systemRed : AppTheme.ink
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 44, bottom: 0, trailing: 12)
            row.configuration = config
            if let raw = UIImage(named: entry.iconName, in: .module, compatibleWith: nil) {
                let icon = UIImageView(image: raw.withRenderingMode(.alwaysOriginal))
                icon.frame = CGRect(x: 14, y: (rowH - 20) * 0.5, width: 20, height: 20)
                icon.isUserInteractionEnabled = false
                row.addSubview(icon)
            }
            row.addAction(UIAction { [weak self] _ in
                self?.dismissCustomPageMenu()
                entry.action()
            }, for: .touchUpInside)
            menu.addSubview(row)
        }
        host.addSubview(menu)
        customPageMenu = menu
        customPageMenuPageIndex = index
        menu.alpha = 0
        menu.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.16, delay: 0,
                       usingSpringWithDamping: 0.9, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            menu.alpha = 1
            menu.transform = .identity
        }
        // V117 (#9): Dismissing must NOT be a blanket tap recogniser on the host — that also
        // fired for the chevron itself, so one tap closed and immediately re-opened the menu
        // ("it always opens again instead of closing"). The recogniser now ignores taps on the
        // menu and on the chevron that opened it, and cancels instead of re-opening.
        let dismissTap = SidebarOutsideTapRecognizer(
            target: self, action: #selector(customMenuTapOutside(_:)))
        dismissTap.cancelsTouchesInView = false
        dismissTap.ignoreRect = sourceRect.insetBy(dx: -10, dy: -10)
        host.addGestureRecognizer(dismissTap)
        customMenuDismissTap = dismissTap
    }

    private var customMenuDismissTap: SidebarOutsideTapRecognizer?

    /// V117 (#9): Tap outside closes the menu. Taps on the chevron itself are ignored by the
    /// recogniser, so the chevron can act as a pure toggle instead of close-then-reopen.
    @objc private func customMenuTapOutside(_ gesture: UITapGestureRecognizer) {
        dismissCustomPageMenu()
    }

    /// Toggles the custom menu for one card — second tap on the same chevron closes it.
    fileprivate func toggleCustomPageMenu(for index: Int, from source: UIView) {
        if customPageMenu != nil && customPageMenuPageIndex == index {
            dismissCustomPageMenu()
        } else {
            showCustomPageMenu(for: index, from: source)
        }
    }

    @objc private func dismissCustomPageMenu() {
        if let tap = customMenuDismissTap { superview?.removeGestureRecognizer(tap) }
        customMenuDismissTap = nil
        customPageMenu?.removeFromSuperview()
        customPageMenu = nil
        customPageMenuPageIndex = nil
    }

    @objc private func endTileTapped() {
        onRequestAddPageMenu?(endTileButton, pageSummaries.count - 1)
    }

    private func loadThumbnail(for summary: PageSummary, into card: SidebarPageCardView) {
        let aspect = summary.template.aspectRatio
        let widthBucket = displayMode == .large ? 480 : 300
        let key = ThumbCacheKey(
            index: summary.index,
            revision: summary.revision,
            aspectKey: Int(round(aspect * 100)),
            widthBucket: widthBucket)
        if let cached = thumbCache[key] {
            card.setThumbnailImage(cached)
            return
        }
        let targetIdx = summary.index
        let targetRev = summary.revision
        let template = summary.template
        let strokes = summary.strokes
        let pixelW = CGFloat(widthBucket)
        let pixelH = max(120, min(920, ceil(pixelW * aspect)))

        guard !inFlightKeys.contains(key) else { return }
        inFlightKeys.insert(key)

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
                if self.cardViews.indices.contains(targetIdx),
                   self.pageSummaries.indices.contains(targetIdx),
                   self.pageSummaries[targetIdx].revision == targetRev {
                    self.cardViews[targetIdx].setThumbnailImage(image)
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
            if let slot = slot(forPage: index), cardViews.indices.contains(slot) {
                cardViews[slot].isMultiSelected = selectedPageIndices.contains(index)
            }
            updateSelectAllButtonTitle()
            UISelectionFeedbackGenerator().selectionChanged()
            return
        }
        activePageIndex = index
        for (slot, card) in cardViews.enumerated() {
            guard visiblePageIndices.indices.contains(slot) else { continue }
            card.isActivePage = (visiblePageIndices[slot] == index)
        }
        if let slot = slot(forPage: index), cardViews.indices.contains(slot) {
            onInteraction?(cardViews[slot], false)
        }
        onSelectPage?(index)
    }

    private func confirmAndDeletePage(at index: Int) {
        guard pageSummaries.count > 1, pageSummaries.indices.contains(index) else { return }
        let presenter = hostViewController ?? nearestViewController()
        // V117 (#9): name the real page number and drop the "jederzeit" sentence.
        let alert = UIAlertController(
            title: "Seite \(index + 1) in den Papierkorb legen?",
            message: nil,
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

        // V110 (#12): Smooth left/right slide animation between "Seiten" (0) and "Gliederung" (1)!
        let toOutline = (newIdx == 1)
        let outgoing = toOutline ? pagesBodyContainer : outlineBodyContainer
        let incoming = toOutline ? outlineBodyContainer : pagesBodyContainer
        let slideWidth = max(120, sectionBodyClipContainer.bounds.width > 1 ? sectionBodyClipContainer.bounds.width : bounds.width)
        let enterOffset: CGFloat = toOutline ? slideWidth : -slideWidth
        let exitOffset: CGFloat = toOutline ? -slideWidth * 0.42 : slideWidth * 0.42

        UIView.transition(with: titleLabel, duration: 0.22, options: .transitionCrossDissolve) {
            self.titleLabel.text = toOutline ? "Gliederung" : "Seiten"
        }

        incoming.layer.removeAllAnimations()
        outgoing.layer.removeAllAnimations()
        incoming.isHidden = false
        incoming.alpha = 0
        incoming.transform = CGAffineTransform(translationX: enterOffset, y: 0)

        if !toOutline {
            controlsRow.isHidden = false
            controlsRow.alpha = 0
            controlsRow.transform = CGAffineTransform(translationX: -22, y: 0)
        }

        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.88,
            initialSpringVelocity: 0.14,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            outgoing.transform = CGAffineTransform(translationX: exitOffset, y: 0)
            outgoing.alpha = 0
            incoming.transform = .identity
            incoming.alpha = 1
            if toOutline {
                self.controlsRow.alpha = 0
                self.controlsRow.transform = CGAffineTransform(translationX: -22, y: 0)
            } else {
                self.controlsRow.alpha = 1
                self.controlsRow.transform = .identity
            }
            // V117 (#9): the containers live inside `sectionBodyClipContainer` and simply
            // translate — calling layoutIfNeeded() here used to reset their frames mid-animation
            // and made the switch look like a hard cut instead of a slide.
        } completion: { _ in
            guard self.sectionSegmented.selectedSegmentIndex == newIdx else { return }
            outgoing.isHidden = true
            outgoing.transform = .identity
            outgoing.alpha = 1
            if toOutline {
                self.controlsRow.isHidden = true
                self.controlsRow.transform = .identity
            }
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

        for (slot, card) in cardViews.enumerated() {
            guard visiblePageIndices.indices.contains(slot) else { continue }
            card.isMultiSelected = false
            card.isActivePage = (visiblePageIndices[slot] == activePageIndex)
            card.setMultiSelectMode(selecting, animated: true)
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
        let allSelected = !pageSummaries.isEmpty && selectedPageIndices.count >= pageSummaries.count
        if allSelected {
            selectedPageIndices.removeAll()
        } else {
            selectedPageIndices = Set(pageSummaries.indices)
        }
        for (slot, card) in cardViews.enumerated() {
            guard visiblePageIndices.indices.contains(slot) else { continue }
            card.isMultiSelected = selectedPageIndices.contains(visiblePageIndices[slot])
        }
        updateSelectAllButtonTitle()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    @objc private func placeholderActionTapped(_ sender: UIControl) {
        let wasPencil = (sender as? MultiSelectPlaceholderActionButton)?.wasPressedByPencil ?? false
        onInteraction?(sender, wasPencil)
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
            guard let hitIdx = cardViews.firstIndex(where: { $0.frame.contains(locInScroll) }) else { return }
            let card = cardViews[hitIdx]
            dragOriginIndex = hitIdx
            dragCurrentIndex = hitIdx
            draggingCard = card
            gridScrollView.isScrollEnabled = false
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
            // Both are SLOTS -> convert to PAGE indices before telling the host to move a page.
            let origin = dragOriginIndex.flatMap {
                visiblePageIndices.indices.contains($0) ? visiblePageIndices[$0] : nil }
            let finalIdx = dragCurrentIndex.flatMap {
                visiblePageIndices.indices.contains($0) ? visiblePageIndices[$0] : nil }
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

    private func updateDragReorderTarget(forGhostCenterInSelf centerInSelf: CGPoint) {
        guard let currentSlot = dragCurrentIndex,
              cardFramesCache.count == cardViews.count,
              visiblePageIndices.indices.contains(currentSlot) else { return }
        // V117 (#9): `dragCurrentIndex` is a SLOT; everything below reorders PAGE indices, so map
        // through `visiblePageIndices`. The old code mixed both and reordered the wrong pages
        // (and moved pages over themselves) as soon as the bookmark filter was active.
        let currentIdx = visiblePageIndices[currentSlot]
        let ptInScroll = convert(centerInSelf, to: gridScrollView)

        var bestSlot = currentSlot
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (i, slotRect) in cardFramesCache.enumerated() {
            let d = hypot(ptInScroll.x - slotRect.midX, ptInScroll.y - slotRect.midY)
            if d < bestDist {
                bestDist = d
                bestSlot = i
            }
        }
        guard bestSlot != currentSlot,
              visiblePageIndices.indices.contains(bestSlot) else { return }
        let bestIdx = visiblePageIndices[bestSlot]

        let movedCard = cardViews.remove(at: currentSlot)
        cardViews.insert(movedCard, at: bestSlot)
        let movedVisible = visiblePageIndices.remove(at: currentSlot)
        visiblePageIndices.insert(movedVisible, at: bestSlot)
        for (i, c) in cardViews.enumerated() where visiblePageIndices.indices.contains(i) {
            c.pageIndex = visiblePageIndices[i]
            c.updatePageNumberOnly(visiblePageIndices[i] + 1)
        }
        if activePageIndex == currentIdx {
            activePageIndex = bestIdx
        } else if currentIdx < activePageIndex && bestIdx >= activePageIndex {
            activePageIndex -= 1
        } else if currentIdx > activePageIndex && bestIdx <= activePageIndex {
            activePageIndex += 1
        }
        dragCurrentIndex = bestSlot
        // V117 (#9): tactile feedback for EVERY slot change while dragging — "Seiten anordnen"
        // used to be completely silent until the drop.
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
        let controlsH: CGFloat = 34
        let controlsY = segY + segH + 10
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

        // V118 fix: the three green pills are SLIM, left-aligned and sit side by side — before
        // they were stretched across the full row width, so they never looked "links" at all.
        let gap: CGFloat = 7
        applyRestingRect(controlsRow, CGRect(x: pad, y: controlsY, width: normalRowW, height: controlsH))
        let pillH = controlsH
        var pillX: CGFloat = 0
        var pillWidths: [CGFloat] = []
        for button in [filterButton, displayButton, selectButton] {
            let fit = button.sizeThatFits(CGSize(width: normalRowW, height: pillH))
            pillWidths.append(max(56, ceil(fit.width) + 4))
        }
        let totalPillW = pillWidths.reduce(0, +) + gap * 2
        if totalPillW > normalRowW {
            let scale = normalRowW / totalPillW
            pillWidths = pillWidths.map { floor($0 * scale) }
        }
        for (i, button) in [filterButton, displayButton, selectButton].enumerated() {
            applyRestingRect(button, CGRect(x: pillX, y: 0, width: pillWidths[i], height: pillH))
            pillX += pillWidths[i] + gap
        }

        let doneX = w - pad - closeSide
        let pillMaxW = max(136, min(220, doneX - pad - 12))
        applyRestingRect(selectDoneButton, CGRect(x: doneX, y: topPad, width: closeSide, height: closeSide))
        applyRestingRect(selectAllGlassButton, CGRect(x: pad, y: topPad, width: pillMaxW, height: closeSide))
        let multiBarY = topPad + closeSide + 12
        let multiBarH: CGFloat = 54
        applyRestingRect(multiSelectActionsScroll, CGRect(x: 0, y: multiBarY, width: w, height: multiBarH))
        // V118: same left alignment as the pills — the action bar starts at the sidebar's pad.
        let itemW: CGFloat = max(72, (w - pad * 2 - 24) / CGFloat(max(1, multiSelectActionButtons.count)))
        var ax = pad
        for btn in multiSelectActionButtons {
            applyRestingRect(btn, CGRect(x: ax, y: 0, width: itemW, height: multiBarH))
            ax += itemW + 8
        }
        multiSelectActionsScroll.contentSize = CGSize(width: max(w, ax - 8 + pad), height: multiBarH)

        if selecting {
            cursorY = multiBarY + multiBarH + 8
        } else if !isOutline {
            cursorY = controlsY + controlsH + 10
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
        gridScrollView.frame = localBody
        emptyStateLabel.frame = CGRect(x: pad + 8, y: localBody.midY - 24,
                                       width: max(80, w - (pad + 8) * 2), height: 48)
        outlineEmptyLabel.frame = CGRect(x: pad + 8, y: localBody.midY - 24,
                                         width: max(80, w - (pad + 8) * 2), height: 48)

        // V117 (#9): when the grid area grows or shrinks (rotation, sheet resize, window mode),
        // keep the page that was roughly centred before the change centred afterwards instead of
        // leaving the user somewhere random in the document.
        let heightChanged = abs(gridScrollView.bounds.height - lastGridHeight) > 0.5
        let centredBefore = heightChanged ? currentlyCentredSlot() : nil
        layoutGridCards()
        lastGridHeight = gridScrollView.bounds.height
        if let centredBefore, cardViews.indices.contains(centredBefore) {
            // `centerPageCard(at:)` works on SLOTS (`cardViews`/`cardFramesCache`), not page
            // indices, so the remembered slot maps 1:1 onto the new layout.
            centerPageCard(at: centredBefore, animated: false)
        }
    }

    private var lastGridHeight: CGFloat = 0

    /// Slot index of the card nearest the vertical middle of the visible grid.
    /// Slot of a PAGE inside `cardViews`, or nil when the filter hides it.
    private func slot(forPage pageIndex: Int) -> Int? {
        visiblePageIndices.firstIndex(of: pageIndex)
    }

    /// Page index of the card nearest the vertical middle of the visible grid.
    private func currentlyCentredPageIndex() -> Int? {
        guard let slot = currentlyCentredSlot(),
              visiblePageIndices.indices.contains(slot) else { return nil }
        return visiblePageIndices[slot]
    }

    private func currentlyCentredSlot() -> Int? {
        guard !cardFramesCache.isEmpty, gridScrollView.bounds.height > 1 else { return nil }
        let midY = gridScrollView.contentOffset.y + gridScrollView.bounds.height * 0.5
        var best: (index: Int, distance: CGFloat)?
        for (i, frame) in cardFramesCache.enumerated() {
            let d = abs(frame.midY - midY)
            if best == nil || d < best!.distance { best = (i, d) }
        }
        return best?.index
    }

    private func layoutGridCards() {
        let w = gridScrollView.bounds.width
        guard w > 1 else { return }

        // V118 fix: the windowed sidebar used 4 columns, which shrank every page tile to a
        // postage stamp and broke the shared "same ratio on every page" look. It now uses the
        // same column count as the slide-in sheet.
        let cols = displayMode.columnCount
        let sidePad: CGFloat = isWindowPresentation ? 24 : (cols == 3 ? 10 : 14)
        let colGap: CGFloat = isWindowPresentation ? 20 : (cols == 3 ? 8 : 12)
        let rowGap: CGFloat = isWindowPresentation ? 22 : (cols == 3 ? 12 : 16)
        let topPad: CGFloat = isWindowPresentation ? 20 : 14
        let bottomPad: CGFloat = 24
        let footerH: CGFloat = cols == 3 ? 22 : 26

        let cellW = max(56, floor((w - sidePad * 2 - colGap * CGFloat(cols - 1)) / CGFloat(cols)))

        cardFramesCache = []
        cardFramesCache.reserveCapacity(cardViews.count)

        // V117 (#9): The "+" end tile is a real cell in the same grid, right after the last
        // visible page — an unfilled tile with a dark-green dashed border.
        let tileAspect: CGFloat = 1.414
        let innerW = max(36, cellW - 10)
        let tileThumbH = round(innerW * tileAspect) + 10

        // V118 fix: EVERY row uses the same tile height. Letting each row size itself from the
        // tallest page in it made the grid jump between row heights and the cards look like they
        // had different ratios. A single uniform slot keeps all previews the same size and puts
        // the bookmark button in the same relative spot on every card.
        let uniformThumbH = round(innerW * tileAspect) + 10
        var y = topPad
        var rowStart = 0
        while rowStart < cardViews.count {
            let rowEnd = min(cardViews.count, rowStart + cols)
            let rowH = max(uniformThumbH, 90) + footerH
            for idx in rowStart..<rowEnd {
                let col = idx - rowStart
                let cx = sidePad + CGFloat(col) * (cellW + colGap)
                let rect = CGRect(x: cx, y: y, width: cellW, height: rowH)
                cardFramesCache.append(rect)
                cardViews[idx].frame = rect
            }
            y += rowH + rowGap
            rowStart = rowEnd
        }

        // V117 (#9) fix: the "+" tile always starts its OWN row. Packing it into the last page
        // row used `cardViews.count % cols`, so after a filter change it landed in a cell that
        // was already occupied — that is what made it look shifted / doubled up next to a page.
        let tileCol = 0
        let tileY = y
        let tileH = max(tileThumbH, 90) + footerH
        let tileX = sidePad + CGFloat(tileCol) * (cellW + colGap)
        endTileButton.frame = CGRect(x: tileX, y: tileY, width: cellW, height: tileH)
        if let dash = endTileButton.layer.sublayers?.first(where: { $0.name == "endTileDash" }) {
            dash.frame = CGRect(x: 4, y: 4, width: max(1, cellW - 8), height: max(1, tileH - 8))
            (dash as? CAShapeLayer)?.path = UIBezierPath(
                roundedRect: dash.bounds, cornerRadius: 3).cgPath
        }
        let tileBottom = tileY + tileH

        let totalH = max(gridScrollView.bounds.height, max(y - rowGap, tileBottom) + bottomPad)
        gridScrollView.contentSize = CGSize(width: w, height: totalH)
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
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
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

    /// Updates the visible label without rebuilding the button (used by the
    /// "Alle Seiten" / "Nur Lesezeichen" filter switch).
    func setTitleText(_ text: String) {
        guard var cfg = configuration else { return }
        var titleAttr = AttributedString(text)
        titleAttr.font = AppTheme.futuraDemi(11.5)
        cfg.attributedTitle = titleAttr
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

    init(symbolName: String, title: String) {
        super.init(frame: .zero)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous
        backgroundColor = .clear

        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        iconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
        iconView.tintColor = AppTheme.penSelection
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        label.text = title
        label.font = AppTheme.futuraMedium(11)
        label.textColor = AppTheme.ink
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        addSubview(label)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(symbolName:title:)") }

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

private final class SidebarPageCardView: UIView {
    /// V110 (#12): Dark green border & active page accent color.
    private static let activeDarkGreen = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.54, blue: 0.32, alpha: 1.0)
            : UIColor(red: 0.11, green: 0.38, blue: 0.21, alpha: 1.0)
    }

    var pageIndex: Int = 0
    var onTap: ((Int) -> Void)?
    var onRequestDelete: ((Int) -> Void)?
    /// V116 (#9): Duplicate this page right below itself, then slide to the copy.
    var onRequestDuplicate: ((Int) -> Void)?
    /// V118: Toggle the bookmark from the card's own button. The second argument tells the
    /// host which surface fired (`true` = the "…" menu row, `false` = the card button) so the
    /// toast wording stays "Favorit" vs. "Lesezeichen".
    var onToggleBookmark: ((Int, Bool) -> Void)?
    /// V117 (#9): The down arrow opens OUR custom menu (never Apple's system menu).
    var onRequestPageMenu: ((Int, UIView) -> Void)?

    private var isBookmarkedPage = false
    private var showsBookmarkButton = true
    /// V117 (#9): side length in the current layout, used by the press animation.
    private var bookmarkRatioSide: CGFloat = 30
    private let bookmarkButton = UIButton(type: .custom)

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
    private let pageNumberLabel = UILabel()
    private let menuChevronButton = UIButton(type: .system)
    private let selectBadge = SelectionCircleBadge(frame: .zero)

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

        pageNumberLabel.font = AppTheme.futuraDemi(12)
        pageNumberLabel.textColor = AppTheme.muted
        pageNumberLabel.textAlignment = .left
        pageNumberLabel.isUserInteractionEnabled = false
        addSubview(pageNumberLabel)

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
        // V117 (#9): custom in-app menu instead of Apple's system menu.
        menuChevronButton.showsMenuAsPrimaryAction = false
        menuChevronButton.addTarget(self, action: #selector(chevronTapped), for: .touchUpInside)
        menuChevronButton.accessibilityLabel = "Seitenoptionen"
        menuChevronButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleChevronHover(_:))))
        menuChevronButton.addTarget(self, action: #selector(chevronTouchDown), for: .touchDown)
        menuChevronButton.addTarget(self, action: #selector(chevronTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(menuChevronButton)

        // V117 (#9): Bookmark button, top-right corner of every page card. Filled when the page
        // is bookmarked, outline when not — WHITE on dark paper, BLACK on light paper (chosen by
        // the actual background at that spot, never by dark mode!).
        bookmarkButton.backgroundColor = .clear
        bookmarkButton.accessibilityLabel = "Lesezeichen"
        bookmarkButton.addTarget(self, action: #selector(bookmarkTapped), for: .touchUpInside)
        bookmarkButton.addTarget(self, action: #selector(bookmarkTouchDown), for: .touchDown)
        bookmarkButton.addTarget(self, action: #selector(bookmarkTouchUp),
                                 for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(bookmarkButton)

        // Bottom-centered larger green circular checkbox (higher inside the paper preview, V110 #6)
        selectBadge.browseSelectedStyle = false
        selectBadge.respectsExternalHidden = true
        selectBadge.isUserInteractionEnabled = false
        selectBadge.isHidden = true
        selectBadge.alpha = 0
        addSubview(selectBadge)

        let tap = UITapGestureRecognizer(target: self, action: #selector(cardTapped))
        addGestureRecognizer(tap)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleCardHover(_:))))

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.activeBorderView.layer.borderColor = Self.activeDarkGreen.cgColor
            self.updateBorderState(animated: false)
            let dark = self.traitCollection.userInterfaceStyle == .dark
            self.shadowContainer.layer.shadowOpacity = dark ? 0.36 : 0.20
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(pageNumber: Int,
                   aspectRatio: CGFloat,
                   isActive: Bool,
                   isMultiSelect: Bool,
                   isSelected: Bool,
                   canDelete: Bool,
                   isBookmarked: Bool,
                   showsBookmarkButton: Bool) {
        self.aspectRatio = max(0.35, min(2.4, aspectRatio))
        self.canDelete = canDelete
        pageNumberLabel.text = "\(pageNumber)"
        isActivePage = isActive
        isMultiSelectMode = isMultiSelect
        isMultiSelected = isSelected
        isBookmarkedPage = isBookmarked
        self.showsBookmarkButton = showsBookmarkButton
        refreshBookmarkButton()
        rebuildMenu()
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

    /// V117 (#9): The options live in the sidebar's OWN custom menu (`showCustomPageMenu`),
    /// so the card only needs to keep the accessibility hint, not an Apple UIMenu.
    private func rebuildMenu() {
        menuChevronButton.menu = nil
        let isBookmarked = isBookmarkedPage
        menuChevronButton.accessibilityHint = isBookmarked
            ? "Von Favoriten entfernen" : "Zu Favoriten hinzufügen"
    }

    /// V117 (#9): Bookmark icon colour is decided by the paper behind it — never by the
    /// system appearance. Filled = bookmarked, outline = not. White artwork on dark paper,
    /// black artwork on light paper.
    private func refreshBookmarkButton() {
        bookmarkButton.isHidden = !showsBookmarkButton || isMultiSelectMode
        guard !bookmarkButton.isHidden else { return }
        // Paper tone at the button's own spot: the loaded thumbnail wins, otherwise the
        // paper colour of the template that is currently painted there.
        let paperColor = thumbnailImageView.image == nil
            ? thumbnailImageView.backgroundColor
            : nil
        let lightPaper = Self.isLightPaper(paperColor ?? templateBackgroundColor)
        let normalName: String
        if isBookmarkedPage {
            normalName = lightPaper ? "B01BookmarkFilledBlack" : "B01BookmarkFilledWhite"
        } else {
            normalName = lightPaper ? "B01Bookmark" : "B01BookmarkOutlineWhite"
        }
        var image = UIImage(named: normalName, in: .module, compatibleWith: nil)
        if image == nil {
            let symbol = isBookmarkedPage ? "bookmark.fill" : "bookmark"
            image = UIImage(systemName: symbol)?.withTintColor(
                lightPaper ? UIColor.black : UIColor.white, renderingMode: .alwaysOriginal)
        }
        bookmarkButton.setImage(image?.withRenderingMode(.alwaysOriginal), for: .normal)
        bookmarkButton.alpha = 0.94
    }

    /// Luminance test on a concrete colour (falls back to "light" for clear/nil).
    private static func isLightPaper(_ color: UIColor?) -> Bool {
        guard let color else { return true }
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            let luminance = 0.299 * r + 0.587 * g + 0.114 * b
            return luminance > 0.55
        }
        var white: CGFloat = 1
        if color.getWhite(&white, alpha: &a) { return white > 0.55 }
        return true
    }

    /// Paper colour of the page this card shows, used when no bitmap is loaded yet.
    private var templateBackgroundColor: UIColor? {
        paperBackgroundColor
    }
    /// Set by the sidebar from the page template so the icon can match the real paper tone.
    var paperBackgroundColor: UIColor = .white

    @objc private func bookmarkTapped() {
        // V118: this is the card's bookmark button -> "Lesezeichen" wording in the host.
        onToggleBookmark?(pageIndex, false)
    }

    /// V117 (#9): the bookmark button shrinks on touch-down and springs back on release,
    /// exactly like the other sidebar buttons.
    @objc private func bookmarkTouchDown() {
        UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        }
    }

    @objc private func bookmarkTouchUp() {
        UIView.animate(withDuration: 0.26, delay: 0,
                       usingSpringWithDamping: 0.55, initialSpringVelocity: 0.7,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bookmarkButton.transform = .identity
        }
    }

    @objc private func chevronTapped() {
        onRequestPageMenu?(pageIndex, menuChevronButton)
    }

    @objc private func chevronTouchDown() {
        isChevronPressed = true
        refreshChevronAppearance()
    }

    @objc private func chevronTouchUp() {
        isChevronPressed = false
        refreshChevronAppearance()
    }

    @objc private func cardTapped() {
        onTap?(pageIndex)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let footerH: CGFloat = w < 100 ? 22 : 26
        let borderGap: CGFloat = 4.5
        let previewSlot = CGRect(
            x: borderGap,
            y: borderGap,
            width: max(20, w - borderGap * 2),
            height: max(20, h - footerH - borderGap * 2))

        // True page aspect ratio fit inside `previewSlot`
        let fitW: CGFloat
        let fitH: CGFloat
        if previewSlot.width * aspectRatio <= previewSlot.height {
            fitW = previewSlot.width
            fitH = round(fitW * aspectRatio)
        } else {
            fitH = previewSlot.height
            fitW = round(fitH / aspectRatio)
        }
        let thumbRect = CGRect(
            x: round(previewSlot.midX - fitW * 0.5),
            y: round(previewSlot.maxY - fitH),
            width: fitW,
            height: fitH)

        shadowContainer.bounds = CGRect(origin: .zero, size: thumbRect.size)
        shadowContainer.center = CGPoint(x: thumbRect.midX, y: thumbRect.midY)
        thumbnailImageView.frame = shadowContainer.bounds
        shadowContainer.layer.shadowPath = UIBezierPath(rect: shadowContainer.bounds).cgPath

        // V118 fix: the bookmark button belongs on the LEFT edge (the user's reading order puts
        // it first) and it is one size step larger. It scales with the card, so it keeps the same
        // ratio on every paper size instead of collapsing to 18 pt on small cards.
        let bookmarkSide: CGFloat = max(30, min(40, thumbRect.width * 0.30))
        bookmarkRatioSide = bookmarkSide
        bookmarkButton.frame = CGRect(x: thumbRect.minX + 3,
                                      y: thumbRect.minY + 3,
                                      width: bookmarkSide, height: bookmarkSide)

        // Dark green border sits cleanly around the preview with a little spacing/gap!
        let borderRect = thumbRect.insetBy(dx: -borderGap, dy: -borderGap)
        activeBorderView.bounds = CGRect(origin: .zero, size: borderRect.size)
        activeBorderView.center = CGPoint(x: borderRect.midX, y: borderRect.midY)

        // V110 (#6): Larger green selection circle positioned cleanly HIGHER inside the paper preview,
        // consistent with MoreTemplates browse & edit cards!
        let badgeSide: CGFloat = w < 100 ? 26 : 32
        let insetFromBottom: CGFloat = w < 100 ? 7 : 10
        let badgeY = round(max(thumbRect.minY + 4, thumbRect.maxY - badgeSide - insetFromBottom))
        selectBadge.bounds = CGRect(origin: .zero, size: CGSize(width: badgeSide, height: badgeSide))
        selectBadge.center = CGPoint(x: round(thumbRect.midX), y: badgeY + badgeSide * 0.5)

        let footerY = h - footerH
        let chevronW: CGFloat = 26
        pageNumberLabel.frame = CGRect(
            x: max(2, thumbRect.minX),
            y: footerY,
            width: max(20, w - chevronW - 4),
            height: footerH)
        let chevRect = CGRect(
            x: min(w - chevronW, max(thumbRect.maxX - chevronW + 4, w - chevronW)),
            y: footerY - 2,
            width: chevronW,
            height: footerH + 4)
        menuChevronButton.bounds = CGRect(origin: .zero, size: chevRect.size)
        menuChevronButton.center = CGPoint(x: chevRect.midX, y: chevRect.midY)
    }
}
