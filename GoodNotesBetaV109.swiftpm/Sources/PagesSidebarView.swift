import UIKit

/// V109 (#12): Persisted display presentation mode for the Pages overview (`Darstellung`).
enum PagesDisplayMode: String, CaseIterable {
    case small  // 3 columns in sidebar ("Klein")
    case large  // Default: 1 column in sidebar ("Groß")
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
        case .large: return 1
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
    var onRotatePage: ((Int, PageRotationDirection) -> Void)?
    var onChangeTemplate: ((Int) -> Void)?

    /// Host view controller used to present the delete confirmation alert.
    weak var hostViewController: UIViewController?

    /// True when hosted inside a compact bottom slide-in sheet.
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
            case .bookmarksOnly: return "Nur Lesezeichen"
            }
        }
    }

    private struct PageSummary {
        let index: Int
        let revision: UInt64
        let template: PageTemplateDescriptor
        let strokes: [InkStroke]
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
    private let selectButton = GreenSidebarPillButton(title: "Auswählen", showsArrow: false)

    // Multi-Select Header & Placeholder Action Bar
    private let selectAllGlassButton = GlassSelectAllPillButton(frame: .zero)
    private let selectDoneButton = GlassCloseButton(frame: .zero)
    private let multiSelectActionsScroll = ButtonScrollView()
    private var multiSelectActionButtons: [MultiSelectPlaceholderActionButton] = []

    private let headerDivider = UIView()
    private let rightDivider = UIView()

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

        // Scrollable Grid Container
        gridScrollView.backgroundColor = .clear
        gridScrollView.alwaysBounceVertical = true
        gridScrollView.showsVerticalScrollIndicator = true
        gridScrollView.delaysContentTouches = true
        gridScrollView.canCancelContentTouches = true
        addSubview(gridScrollView)

        emptyStateLabel.font = AppTheme.futuraMedium(14)
        emptyStateLabel.textColor = AppTheme.muted
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.numberOfLines = 0
        emptyStateLabel.isHidden = true
        addSubview(emptyStateLabel)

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
        if isMultiSelectMode {
            isMultiSelectMode = false
            selectedPageIndices.removeAll()
        }
        filterMode = .allPages
        filterButton.menu = buildFilterMenu()
        displayButton.menu = buildDisplayMenu()
        pendingCenterPageIndex = mostVisiblePageIndex
        updateModeVisibility()
        setNeedsLayout()
        layoutIfNeeded()
        centerPageCard(at: mostVisiblePageIndex, animated: false)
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
                strokes: pages[i].strokes))
        }
        pageSummaries = nextSummaries
        activePageIndex = clampedActive
        selectedPageIndices = selectedPageIndices.filter { $0 >= 0 && $0 < pages.count }

        if draggingCard == nil {
            if countChanged || cardViews.count != pages.count {
                rebuildCards()
            } else {
                refreshAllCards()
            }
            updateSelectAllButtonTitle()
            setNeedsLayout()
            if let centerIdx = pendingCenterPageIndex {
                pendingCenterPageIndex = nil
                layoutIfNeeded()
                centerPageCard(at: centerIdx, animated: false)
            } else if scrollToActive {
                layoutIfNeeded()
                centerPageCard(at: clampedActive, animated: false)
            }
        }
    }

    func invalidateAllThumbnails() {
        thumbCache.removeAll()
        inFlightKeys.removeAll()
        refreshAllCards()
    }

    func centerPageCard(at index: Int, animated: Bool) {
        guard cardViews.indices.contains(index),
              cardFramesCache.indices.contains(index),
              gridScrollView.bounds.height > 1 else { return }
        let frame = cardFramesCache[index]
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
    }

    private func buildFilterMenu() -> UIMenu {
        let allAction = UIAction(
            title: FilterMode.allPages.title,
            state: filterMode == .allPages ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.filterMode = .allPages
            self.filterButton.menu = self.buildFilterMenu()
            self.updateModeVisibility()
            self.setNeedsLayout()
        }
        let bookmarkAction = UIAction(
            title: FilterMode.bookmarksOnly.title,
            state: filterMode == .bookmarksOnly ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.filterMode = .bookmarksOnly
            self.filterButton.menu = self.buildFilterMenu()
            self.updateModeVisibility()
            self.setNeedsLayout()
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
                self.refreshAllCards()
                self.setNeedsLayout()
                self.layoutIfNeeded()
                self.centerPageCard(at: self.activePageIndex, animated: false)
            }
        }
        return UIMenu(children: actions)
    }

    private func updateModeVisibility() {
        let isOutline = (sectionSegmented.selectedSegmentIndex == 1)
        let selecting = isMultiSelectMode && !isOutline

        titleLabel.text = isOutline ? "Gliederung" : "Seiten"
        titleLabel.isHidden = selecting
        closeButton.isHidden = selecting
        sectionSegmented.isHidden = selecting
        controlsRow.isHidden = selecting || isOutline

        selectAllGlassButton.isHidden = !selecting
        selectDoneButton.isHidden = !selecting
        multiSelectActionsScroll.isHidden = !selecting

        if isOutline {
            gridScrollView.isHidden = true
            emptyStateLabel.isHidden = true
        } else if filterMode == .bookmarksOnly {
            gridScrollView.isHidden = true
            emptyStateLabel.text = "Keine Lesezeichen vorhanden."
            emptyStateLabel.isHidden = false
        } else {
            gridScrollView.isHidden = false
            emptyStateLabel.isHidden = true
        }

        for (i, card) in cardViews.enumerated() {
            card.isMultiSelectMode = selecting
            card.isMultiSelected = selectedPageIndices.contains(i)
            card.isActivePage = (i == activePageIndex)
        }
        updateSelectAllButtonTitle()
    }

    private func updateSelectAllButtonTitle() {
        let allSelected = !pageSummaries.isEmpty && selectedPageIndices.count >= pageSummaries.count
        selectAllGlassButton.setTitleText(allSelected ? "Alle abwählen" : "Alle auswählen")
    }

    // MARK: - Cards Management & Async Live Thumbnails

    private func rebuildCards() {
        for c in cardViews { c.removeFromSuperview() }
        cardViews.removeAll()
        for i in pageSummaries.indices {
            let card = SidebarPageCardView(frame: .zero)
            card.pageIndex = i
            card.onTap = { [weak self] tappedIdx in
                self?.handleCardTapped(at: tappedIdx)
            }
            card.onRequestDelete = { [weak self] delIdx in
                self?.confirmAndDeletePage(at: delIdx)
            }
            gridScrollView.addSubview(card)
            cardViews.append(card)
        }
        refreshAllCards()
    }

    private func refreshAllCards() {
        let canDelete = pageSummaries.count > 1
        let selecting = isMultiSelectMode && sectionSegmented.selectedSegmentIndex == 0
        for (i, card) in cardViews.enumerated() where pageSummaries.indices.contains(i) {
            let summary = pageSummaries[i]
            card.pageIndex = i
            card.configure(
                pageNumber: i + 1,
                aspectRatio: summary.template.aspectRatio,
                isActive: i == activePageIndex,
                isMultiSelect: selecting,
                isSelected: selectedPageIndices.contains(i),
                canDelete: canDelete)
            loadThumbnail(for: summary, into: card)
        }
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
            if cardViews.indices.contains(index) {
                cardViews[index].isMultiSelected = selectedPageIndices.contains(index)
            }
            updateSelectAllButtonTitle()
            UISelectionFeedbackGenerator().selectionChanged()
            return
        }
        activePageIndex = index
        for (i, card) in cardViews.enumerated() {
            card.isActivePage = (i == index)
        }
        if cardViews.indices.contains(index) {
            onInteraction?(cardViews[index], false)
        }
        onSelectPage?(index)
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
        if sender.selectedSegmentIndex == 1 && isMultiSelectMode {
            isMultiSelectMode = false
            selectedPageIndices.removeAll()
        }
        updateModeVisibility()
        setNeedsLayout()
    }

    @objc private func enterMultiSelectTapped() {
        onInteraction?(selectButton, false)
        isMultiSelectMode = true
        selectedPageIndices.removeAll()
        updateModeVisibility()
        setNeedsLayout()
    }

    @objc private func exitMultiSelectTapped() {
        onInteraction?(selectDoneButton, selectDoneButton.wasPressedByPencil)
        isMultiSelectMode = false
        selectedPageIndices.removeAll()
        updateModeVisibility()
        setNeedsLayout()
    }

    @objc private func toggleSelectAllTapped() {
        onInteraction?(selectAllGlassButton, false)
        let allSelected = !pageSummaries.isEmpty && selectedPageIndices.count >= pageSummaries.count
        if allSelected {
            selectedPageIndices.removeAll()
        } else {
            selectedPageIndices = Set(pageSummaries.indices)
        }
        for (i, card) in cardViews.enumerated() {
            card.isMultiSelected = selectedPageIndices.contains(i)
        }
        updateSelectAllButtonTitle()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    @objc private func placeholderActionTapped(_ sender: UIControl) {
        onInteraction?(sender, false)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    // MARK: - Long-Press Drag-and-Drop Reordering (PenPaletteViewController-style Live Empty Gap)

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === longPressRecognizer {
            return !isMultiSelectMode &&
                   sectionSegmented.selectedSegmentIndex == 0 &&
                   filterMode == .allPages &&
                   pageSummaries.count > 1
        }
        return true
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
                    self.gridScrollView.isScrollEnabled = true
                    if let o = origin, let f = finalIdx, o != f {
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

        if selecting {
            // Multi-Select Header: Wide Liquid Glass "Alle auswählen" pill top-left + green checkmark top-right
            let doneX = w - pad - closeSide
            selectDoneButton.frame = CGRect(x: doneX, y: cursorY, width: closeSide, height: closeSide)
            let pillMaxW = max(136, min(220, doneX - pad - 12))
            selectAllGlassButton.frame = CGRect(x: pad, y: cursorY, width: pillMaxW, height: closeSide)
            cursorY += closeSide + 12

            // Directly below: horizontal placeholder icon+label action bar
            let barH: CGFloat = 54
            multiSelectActionsScroll.frame = CGRect(x: 0, y: cursorY, width: w, height: barH)
            let itemW: CGFloat = max(72, (w - pad * 2 - 24) / CGFloat(max(1, multiSelectActionButtons.count)))
            var ax = pad
            for btn in multiSelectActionButtons {
                btn.frame = CGRect(x: ax, y: 0, width: itemW, height: barH)
                ax += itemW + 8
            }
            multiSelectActionsScroll.contentSize = CGSize(width: max(w, ax - 8 + pad), height: barH)
            cursorY += barH + 8
        } else {
            // Normal Header: "Seiten" / "Gliederung" title + Liquid Glass X button
            titleLabel.frame = CGRect(x: pad, y: cursorY, width: max(60, w - pad * 2 - closeSide - 8), height: closeSide)
            closeButton.frame = CGRect(x: w - pad - closeSide, y: cursorY, width: closeSide, height: closeSide)
            cursorY += closeSide + 10

            // Directly below title: Segmented Control ("Seiten" | "Gliederung")
            let segH: CGFloat = 34
            sectionSegmented.frame = CGRect(x: pad, y: cursorY, width: max(120, w - pad * 2), height: segH)
            cursorY += segH + 10

            // Below Segmented Control (when on "Seiten"): 3 equal-width green buttons
            if !isOutline {
                let rowH: CGFloat = 34
                let gap: CGFloat = 7
                let rowW = max(120, w - pad * 2)
                controlsRow.frame = CGRect(x: pad, y: cursorY, width: rowW, height: rowH)
                let btnW = (rowW - gap * 2) / 3.0
                filterButton.frame = CGRect(x: 0, y: 0, width: btnW, height: rowH)
                displayButton.frame = CGRect(x: btnW + gap, y: 0, width: btnW, height: rowH)
                selectButton.frame = CGRect(x: (btnW + gap) * 2, y: 0, width: btnW, height: rowH)
                cursorY += rowH + 10
            }
        }

        headerDivider.frame = CGRect(x: 0, y: cursorY, width: w, height: 0.6)
        rightDivider.frame = CGRect(x: w - 0.6, y: 0, width: 0.6, height: h)

        let bodyRect = CGRect(x: 0, y: cursorY + 0.6, width: w, height: max(1, h - cursorY - 0.6))
        gridScrollView.frame = bodyRect
        emptyStateLabel.frame = CGRect(x: pad + 8, y: bodyRect.midY - 24, width: max(80, w - (pad + 8) * 2), height: 48)

        layoutGridCards()
    }

    private func layoutGridCards() {
        let w = gridScrollView.bounds.width
        guard w > 1 else { return }

        let cols = isWindowPresentation ? 4 : displayMode.columnCount
        let sidePad: CGFloat = isWindowPresentation ? 24 : (cols == 3 ? 10 : 18)
        let colGap: CGFloat = isWindowPresentation ? 20 : (cols == 3 ? 8 : 14)
        let rowGap: CGFloat = isWindowPresentation ? 22 : (cols == 3 ? 12 : 18)
        let topPad: CGFloat = isWindowPresentation ? 20 : 14
        let bottomPad: CGFloat = 24
        let footerH: CGFloat = cols == 3 ? 22 : 28

        let cellW = max(56, floor((w - sidePad * 2 - colGap * CGFloat(cols - 1)) / CGFloat(cols)))

        cardFramesCache = []
        cardFramesCache.reserveCapacity(cardViews.count)

        var y = topPad
        var rowStart = 0
        while rowStart < cardViews.count {
            let rowEnd = min(cardViews.count, rowStart + cols)
            var maxThumbH: CGFloat = 0
            for idx in rowStart..<rowEnd {
                let aspect = pageSummaries.indices.contains(idx) ? pageSummaries[idx].template.aspectRatio : 1.414
                let clampedAspect = max(0.55, min(1.85, aspect))
                let innerW = max(36, cellW - 10)
                let thumbH = round(innerW * clampedAspect) + 10
                maxThumbH = max(maxThumbH, thumbH)
            }
            let rowH = maxThumbH + footerH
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

        let totalH = max(gridScrollView.bounds.height, y - rowGap + bottomPad)
        gridScrollView.contentSize = CGSize(width: w, height: totalH)
    }
}

// MARK: - Equal-Width Green Sidebar Pill Button ("Alle Seiten", "Darstellung", "Auswählen")

private final class GreenSidebarPillButton: UIButton {
    init(title: String, showsArrow: Bool) {
        super.init(frame: .zero)
        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = AppTheme.penSelection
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
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:showsArrow:)") }
}

// MARK: - Wide Liquid Glass "Alle auswählen" / "Alle abwählen" Pill Button

private final class GlassSelectAllPillButton: UIControl {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)

        blurView.isUserInteractionEnabled = false
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = 0.8
        blurView.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
        addSubview(blurView)

        titleLabel.text = "Alle auswählen"
        titleLabel.font = AppTheme.futuraDemi(14)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func setTitleText(_ text: String) {
        titleLabel.text = text
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
                self.alpha = self.isHighlighted ? 0.84 : 1.0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = bounds.height * 0.5
        blurView.frame = bounds
        blurView.layer.cornerRadius = r
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: r).cgPath
        titleLabel.frame = bounds.insetBy(dx: 12, dy: 0)
    }
}

// MARK: - Multi-Select Placeholder Action Button (Icon + Label)

private final class MultiSelectPlaceholderActionButton: UIControl {
    private let iconView = UIImageView()
    private let label = UILabel()

    init(symbolName: String, title: String) {
        super.init(frame: .zero)
        layer.cornerRadius = 10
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
    }

    required init?(coder: NSCoder) { fatalError("Use init(symbolName:title:)") }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? AppTheme.hover : .clear
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = CGRect(x: (bounds.width - 22) * 0.5, y: 6, width: 22, height: 22)
        label.frame = CGRect(x: 2, y: 31, width: max(10, bounds.width - 4), height: 16)
    }
}

// MARK: - V109 (#12) Sharp-Cornered Shadow Page Thumbnail Card with Gapped Green Active Border

private final class SidebarPageCardView: UIView {
    var pageIndex: Int = 0
    var onTap: ((Int) -> Void)?
    var onRequestDelete: ((Int) -> Void)?

    var isActivePage: Bool = false {
        didSet { updateBorderState() }
    }
    var isMultiSelectMode: Bool = false {
        didSet { updateSelectionBadgeState() }
    }
    var isMultiSelected: Bool = false {
        didSet { updateSelectionBadgeState() }
    }

    private var aspectRatio: CGFloat = 1.414
    private var canDelete: Bool = true

    /// Outer green border container with 3.5 pt breathing gap around the sharp page preview.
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

        // Green border with little spacing/gap around the active page preview
        activeBorderView.backgroundColor = .clear
        activeBorderView.layer.cornerRadius = 3
        activeBorderView.layer.borderWidth = 2.5
        activeBorderView.layer.borderColor = AppTheme.penSelection.cgColor
        activeBorderView.isUserInteractionEnabled = false
        activeBorderView.isHidden = true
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

        let chevronCfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        menuChevronButton.setImage(UIImage(systemName: "chevron.down", withConfiguration: chevronCfg), for: .normal)
        menuChevronButton.tintColor = AppTheme.muted
        menuChevronButton.showsMenuAsPrimaryAction = true
        menuChevronButton.accessibilityLabel = "Seitenoptionen"
        addSubview(menuChevronButton)

        // Bottom-centered green circular checkbox (same component as MoreTemplates Edit mode)
        selectBadge.browseSelectedStyle = false
        selectBadge.isUserInteractionEnabled = false
        selectBadge.isHidden = true
        addSubview(selectBadge)

        let tap = UITapGestureRecognizer(target: self, action: #selector(cardTapped))
        addGestureRecognizer(tap)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.activeBorderView.layer.borderColor = AppTheme.penSelection.cgColor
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
                   canDelete: Bool) {
        self.aspectRatio = max(0.35, min(2.4, aspectRatio))
        self.canDelete = canDelete
        pageNumberLabel.text = "\(pageNumber)"
        isActivePage = isActive
        isMultiSelectMode = isMultiSelect
        isMultiSelected = isSelected
        rebuildMenu()
        setNeedsLayout()
    }

    func updatePageNumberOnly(_ pageNumber: Int) {
        pageNumberLabel.text = "\(pageNumber)"
    }

    func setThumbnailImage(_ image: UIImage) {
        thumbnailImageView.image = image
    }

    private func updateBorderState() {
        activeBorderView.isHidden = !isActivePage || isMultiSelectMode
        pageNumberLabel.textColor = (isActivePage && !isMultiSelectMode) ? AppTheme.penSelection : AppTheme.muted
    }

    private func updateSelectionBadgeState() {
        selectBadge.isChecked = isMultiSelected
        selectBadge.isHidden = !isMultiSelectMode
        menuChevronButton.isHidden = isMultiSelectMode
        updateBorderState()
    }

    private func rebuildMenu() {
        let trashIcon: UIImage?
        if let raw = UIImage(named: "B01Delete", in: .module, compatibleWith: nil) {
            trashIcon = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: 18, height: 18))
            }.withRenderingMode(.alwaysOriginal)
        } else {
            trashIcon = UIImage(systemName: "trash")
        }
        let deleteAction = UIAction(
            title: "In den Papierkorb",
            image: trashIcon,
            attributes: canDelete ? [.destructive] : [.destructive, .disabled]
        ) { [weak self] _ in
            guard let self else { return }
            self.onRequestDelete?(self.pageIndex)
        }
        menuChevronButton.menu = UIMenu(children: [deleteAction])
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

        shadowContainer.frame = thumbRect
        thumbnailImageView.frame = shadowContainer.bounds
        shadowContainer.layer.shadowPath = UIBezierPath(rect: shadowContainer.bounds).cgPath

        // Green border sits cleanly around the preview with a little spacing/gap!
        activeBorderView.frame = thumbRect.insetBy(dx: -borderGap, dy: -borderGap)

        // Bottom-centered green selection circle (same size & placement as MoreTemplates Edit mode)
        let badgeSide: CGFloat = w < 100 ? 22 : 28
        selectBadge.frame = CGRect(
            x: round(thumbRect.midX - badgeSide * 0.5),
            y: round(thumbRect.maxY - badgeSide * 0.5 - 2),
            width: badgeSide,
            height: badgeSide)

        let footerY = h - footerH
        let chevronW: CGFloat = 26
        pageNumberLabel.frame = CGRect(
            x: max(2, thumbRect.minX),
            y: footerY,
            width: max(20, w - chevronW - 4),
            height: footerH)
        menuChevronButton.frame = CGRect(
            x: min(w - chevronW, max(thumbRect.maxX - chevronW + 4, w - chevronW)),
            y: footerY - 2,
            width: chevronW,
            height: footerH + 4)
    }
}
