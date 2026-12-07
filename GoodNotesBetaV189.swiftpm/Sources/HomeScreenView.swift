import UIKit

// MARK: - V185–V189 (#2, #10, #16–#19, #22): Home Screen ("GoodNotes Advanced") + Persistent Folder System

/// Filter options presented in the Home Screen filter bubble popover.
/// Functional in V189 (#22); always resets back to `.all` when returning to Home.
enum HomeDocumentFilter: String, CaseIterable {
    case all = "Alle"
    case favorites = "Favoriten"
    case documents = "Dokumente"
    case folders = "Ordner"
}

/// Start screen shown at app launch and when returning from the Editor.
/// Keeps the Editor and all open tabs resident in memory while Home is visible.
/// V189: Persists folders (including favorite state) only; `"Notizbuch"` opens an empty placeholder modal.
final class HomeScreenView: UIView, UIScrollViewDelegate, UIDropInteractionDelegate {
    var onOpenEditor: ((UIView) -> Void)?
    var onTapSettings: (() -> Void)?
    weak var hostViewController: UIViewController?

    /// Exposed so the host VC can zoom the Editor directly out of this button's frame.
    let openButton = UIButton(type: .custom)
    private var isOpenButtonHovered = false

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    /// V189 (#2): Aerial monochrome white-and-gray ocean waves header backdrop + seamless overscroll extension.
    private let headerExtensionView = HomeOceanWavesBackdropView()
    private let headerBandView = UIView()
    private let headerOceanView = HomeOceanWavesBackdropView()
    private let headerDivider = UIView()

    /// V189 (#2): Lower murky sage-green to gray irregular slime-drip backdrop.
    private let slimeBackdropView = HomeSlimeBackdropView()

    /// V189 (#2): True optical monochrome Liquid Glass uniform-stroke "Hello" script title.
    private let titleHost = HomeLiquidGlassTitleView()
    private let subtitleLabel = UILabel()

    /// Toolbar placed inside the lower document area below the ocean wave header.
    private let documentsHeadingLabel = UILabel()
    private let filterPillContainer = UIView()
    private var filterGlassView: UIVisualEffectView?
    private let filterButton = HomeLabeledIconButton(assetName: "B03FilterGreen", title: HomeDocumentFilter.all.rawValue)

    /// Combined right-side Liquid Glass pill: elongated `Neu` (`[+ | Neu]`) + `Einstellungen`.
    private let actionsPillContainer = UIView()
    private var actionsGlassView: UIVisualEffectView?
    private let actionsDivider = UIView()
    private let newButton = HomeLabeledIconButton(assetName: "B03PlusGreen", title: "Neu")
    private let settingsButton = HomeSquareIconButton(assetName: "G15SettingsGreen", tintWithInk: false)

    /// V189 (#18): Folder stage below the "Dokumente" toolbar with calm transitions & unclipped GlassBackButton.
    private let folderClipView = UIView()
    private let folderStageView = UIView()
    private let subfolderHeaderView = UIView()
    private let backButton = GlassBackButton(frame: .zero)
    private let breadcrumbScrollView = UIScrollView()
    private var breadcrumbViews: [UIView] = []
    private var isBackDropActive = false
    private var isNavigatingFolder = false

    private let emptyStateLabel = UILabel()
    private var folderCells: [HomeFolderCellView] = []
    private var cellByID: [UUID: HomeFolderCellView] = [:]

    /// Subtle transient feedback toast (e.g. copy/paste confirmation).
    private let toastLabel = UILabel()
    private var toastWorkItem: DispatchWorkItem?

    private var currentFolderID: UUID? = nil
    private var selectedFilter: HomeDocumentFilter = .all
    private var selectedSort: HomeDocumentSort = HomeDocumentSort.persisted

    /// V189 (#22): Session-frozen ordering per folder level (`nil` key = root via sentinel UUID).
    /// Populated lazily from `selectedSort` ONLY when opening the Home Screen — edits never re-sort live!
    private static let rootOrderKey = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    private var displayedOrderByParent: [UUID: [UUID]] = [:]

    private weak var activeFilterPopover: HomeFilterPopoverOverlay?
    private weak var activeNewPopover: HomeNewItemPopoverOverlay?
    private weak var activeFolderMenu: HomeFolderActionMenuOverlay?
    private weak var activeFolderMenuAnchor: UIView?
    private weak var activeFolderModal: HomeFolderEditorModalOverlay?
    private weak var activeNotebookModal: HomeCreateNotebookModalOverlay?

    private var isHeadingHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true

        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        scrollView.backgroundColor = .clear
        addSubview(scrollView)

        contentView.backgroundColor = .clear
        scrollView.addSubview(contentView)

        // Seamless pull-down ocean waves extension above y = 0.
        contentView.addSubview(headerExtensionView)

        // Lower murky sage-green -> gray irregular slime-drip overlay.
        contentView.addSubview(slimeBackdropView)

        headerBandView.backgroundColor = .clear
        headerBandView.clipsToBounds = true
        contentView.addSubview(headerBandView)

        headerBandView.addSubview(headerOceanView)
        headerBandView.addSubview(titleHost)

        subtitleLabel.text = "Notizbücher, Skizzen & PDFs"
        subtitleLabel.font = AppTheme.futuraMedium(14.5)
        subtitleLabel.textAlignment = .center
        subtitleLabel.isUserInteractionEnabled = false
        subtitleLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        subtitleLabel.layer.shadowRadius = 4
        headerBandView.addSubview(subtitleLabel)

        headerDivider.isUserInteractionEnabled = false
        contentView.addSubview(headerDivider)

        // Improvised `Öffnen` button kept tidily centered at bottom of the upper header area.
        openButton.setTitle("Öffnen", for: .normal)
        openButton.titleLabel?.font = AppTheme.futuraDemi(15.0)
        openButton.layer.cornerRadius = 18
        openButton.layer.cornerCurve = .continuous
        openButton.layer.shadowColor = UIColor.black.cgColor
        openButton.layer.shadowOpacity = 0.16
        openButton.layer.shadowRadius = 10
        openButton.layer.shadowOffset = CGSize(width: 0, height: 4)
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)
        openButton.addTarget(self, action: #selector(openPressChanged),
                             for: [.touchDown, .touchDragEnter, .touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        openButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleOpenHover(_:))))
        openButton.accessibilityLabel = "Editor öffnen"
        headerBandView.addSubview(openButton)

        // Lower area toolbar: "Dokumente" heading + Filter pill + [Neu | Einstellungen] pill.
        documentsHeadingLabel.text = "Dokumente"
        documentsHeadingLabel.font = AppTheme.futuraDemi(26.0)
        documentsHeadingLabel.isUserInteractionEnabled = true
        let headingTap = UITapGestureRecognizer(target: self, action: #selector(documentsHeadingTapped))
        documentsHeadingLabel.addGestureRecognizer(headingTap)
        documentsHeadingLabel.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHeadingHover(_:))))
        contentView.addSubview(documentsHeadingLabel)

        configureGlassPill(container: filterPillContainer, storage: &filterGlassView)
        filterButton.accessibilityLabel = "Filter: \(selectedFilter.rawValue)"
        filterButton.addTarget(self, action: #selector(filterTapped), for: .touchUpInside)
        filterPillContainer.addSubview(filterButton)
        contentView.addSubview(filterPillContainer)

        configureGlassPill(container: actionsPillContainer, storage: &actionsGlassView)
        newButton.accessibilityLabel = "Neu"
        newButton.addTarget(self, action: #selector(newTapped), for: .touchUpInside)
        actionsPillContainer.addSubview(newButton)

        actionsDivider.isUserInteractionEnabled = false
        actionsPillContainer.addSubview(actionsDivider)

        settingsButton.accessibilityLabel = "Einstellungen"
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        actionsPillContainer.addSubview(settingsButton)
        contentView.addSubview(actionsPillContainer)

        // Folder stage (horizontally clipped only inside generous bounds so GlassBackButton shadow is never cut off!).
        folderClipView.backgroundColor = .clear
        folderClipView.clipsToBounds = true
        contentView.addSubview(folderClipView)

        folderStageView.backgroundColor = .clear
        folderClipView.addSubview(folderStageView)

        subfolderHeaderView.backgroundColor = .clear
        subfolderHeaderView.clipsToBounds = false
        subfolderHeaderView.isHidden = true
        folderStageView.addSubview(subfolderHeaderView)

        // V189 (#18): Standard Liquid Glass back button (`GlassBackButton`), unclipped & debounced!
        backButton.setSymbol(name: "chevron.left", pointSize: 14.0, weight: .semibold)
        backButton.accessibilityLabel = "Zurück"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backButton.addInteraction(UIDropInteraction(delegate: self))
        subfolderHeaderView.addSubview(backButton)

        breadcrumbScrollView.showsHorizontalScrollIndicator = false
        breadcrumbScrollView.showsVerticalScrollIndicator = false
        breadcrumbScrollView.backgroundColor = .clear
        breadcrumbScrollView.alwaysBounceHorizontal = false
        subfolderHeaderView.addSubview(breadcrumbScrollView)

        emptyStateLabel.font = AppTheme.futuraMedium(15.5)
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.numberOfLines = 2
        emptyStateLabel.isUserInteractionEnabled = false
        folderStageView.addSubview(emptyStateLabel)

        // Transient pill toast for Copy / Paste feedback
        toastLabel.font = AppTheme.futuraDemi(13.5)
        toastLabel.textAlignment = .center
        toastLabel.layer.cornerRadius = 16
        toastLabel.layer.cornerCurve = .continuous
        toastLabel.clipsToBounds = true
        toastLabel.alpha = 0
        toastLabel.isUserInteractionEnabled = false
        addSubview(toastLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
        applySortOnHomeOpen()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureGlassPill(container: UIView, storage: inout UIVisualEffectView?) {
        container.backgroundColor = .clear
        container.layer.cornerRadius = 21
        container.layer.cornerCurve = .continuous
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.12
        container.layer.shadowRadius = 10
        container.layer.shadowOffset = CGSize(width: 0, height: 3)

        let effect: UIVisualEffect
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect()
            glass.isInteractive = true
            effect = glass
        } else {
            effect = UIBlurEffect(style: .systemChromeMaterial)
        }
        #else
        effect = UIBlurEffect(style: .systemChromeMaterial)
        #endif
        let glassView = UIVisualEffectView(effect: effect)
        glassView.layer.cornerRadius = 21
        glassView.layer.cornerCurve = .continuous
        glassView.clipsToBounds = true
        glassView.isUserInteractionEnabled = false
        container.addSubview(glassView)
        storage = glassView
    }

    private func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        backgroundColor = dark
            ? UIColor(red: 0.082, green: 0.082, blue: 0.090, alpha: 1.0)
            : UIColor(red: 0.908, green: 0.912, blue: 0.922, alpha: 1.0)

        headerExtensionView.updateTheme(isDark: dark)
        headerOceanView.updateTheme(isDark: dark)
        titleHost.updateTheme(isDark: dark)
        slimeBackdropView.updateTheme(isDark: dark)

        headerDivider.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.14)
            : UIColor.black.withAlphaComponent(0.12)

        subtitleLabel.textColor = dark
            ? UIColor(white: 0.88, alpha: 0.90)
            : UIColor(white: 0.14, alpha: 0.82)
        subtitleLabel.layer.shadowColor = (dark ? UIColor.black : UIColor.white).cgColor
        subtitleLabel.layer.shadowOpacity = dark ? 0.65 : 0.85

        updateOpenButtonColors()

        // High-contrast crisp heading over the murky sage-green slime top band.
        documentsHeadingLabel.textColor = dark
            ? UIColor(white: 0.97, alpha: 1.0)
            : UIColor(white: 0.10, alpha: 1.0)
        actionsDivider.backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.16 : 0.11)

        if #available(iOS 26.0, *) {
            filterGlassView?.backgroundColor = .clear
            actionsGlassView?.backgroundColor = .clear
        } else {
            let tint = (dark ? UIColor.white : UIColor.white).withAlphaComponent(dark ? 0.08 : 0.55)
            filterGlassView?.backgroundColor = tint
            actionsGlassView?.backgroundColor = tint
        }

        emptyStateLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.48)
            : UIColor.black.withAlphaComponent(0.45)

        toastLabel.backgroundColor = dark
            ? UIColor(white: 0.22, alpha: 0.95)
            : UIColor(white: 0.14, alpha: 0.90)
        toastLabel.textColor = .white

        rebuildBreadcrumbs()
        for cell in folderCells { cell.refreshTheme() }
        filterButton.refreshTheme()
        newButton.refreshTheme()
        settingsButton.refreshTheme()
    }

    private func updateOpenButtonColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let base = AppTheme.penSelection
        openButton.backgroundColor = openButton.isHighlighted
            ? base.withAlphaComponent(0.80)
            : (isOpenButtonHovered ? base.withAlphaComponent(0.92) : base)
        openButton.setTitleColor(.white, for: .normal)
        openButton.layer.borderWidth = 0.75
        openButton.layer.borderColor = UIColor.white.withAlphaComponent(dark ? 0.28 : 0.45).cgColor
    }

    // MARK: - V189 (#22): Open-Only Sorting Snapshot + Functional Filter

    private func orderKey(for parentID: UUID?) -> UUID {
        parentID ?? Self.rootOrderKey
    }

    /// Ensures `displayedOrderByParent[key]` exists (seeded once from `selectedSort`)
    /// and reconciles added/deleted IDs WITHOUT re-sorting existing items live!
    private func orderedFolders(in parentID: UUID?, appendNewIDs: [UUID] = []) -> [HomeFolderItem] {
        let store = HomeFolderStore.shared
        let allInParent = store.allFolders.filter { $0.parentID == parentID }
        let byID = Dictionary(uniqueKeysWithValues: allInParent.map { ($0.id, $0) })
        let key = orderKey(for: parentID)

        if displayedOrderByParent[key] == nil {
            // Fresh snapshot taken using the persisted sort order when opening Home (or first visiting folder).
            let sorted = HomeFolderStore.sortItems(allInParent, by: selectedSort)
            displayedOrderByParent[key] = sorted.map(\.id)
        } else {
            // Keep existing items at their exact positions; drop removed IDs; append any brand-new IDs.
            var order = displayedOrderByParent[key]!.filter { byID[$0] != nil }
            var seen = Set(order)
            for id in appendNewIDs where byID[id] != nil && !seen.contains(id) {
                order.append(id)
                seen.insert(id)
            }
            for item in allInParent where !seen.contains(item.id) {
                order.append(item.id)
                seen.insert(item.id)
            }
            displayedOrderByParent[key] = order
        }

        let ordered = (displayedOrderByParent[key] ?? []).compactMap { byID[$0] }
        switch selectedFilter {
        case .all, .folders:
            return ordered
        case .favorites:
            return ordered.filter(\.isFavorite)
        case .documents:
            // No standalone notebooks/documents persisted yet in V189.
            return []
        }
    }

    private func emptyMessageForCurrentState() -> String {
        switch selectedFilter {
        case .favorites:
            return "Keine Favoriten vorhanden"
        case .documents:
            return "Keine Dokumente vorhanden"
        case .folders:
            return currentFolderID == nil ? "Noch keine Ordner" : "Keine Unterordner"
        case .all:
            return currentFolderID == nil ? "Noch keine Elemente" : "Dieser Ordner ist leer"
        }
    }

    // MARK: - Folder Grid Management & Calm Navigation (V189 #18)

    private enum NavigationDirection {
        case none
        case push    // calm slide right-to-left (opening a folder)
        case pop     // calm slide left-to-right (going back to parent / root / breadcrumb)
    }

    private func navigateToFolder(_ targetID: UUID?, direction: NavigationDirection) {
        if direction != .none && isNavigatingFolder { return }
        dismissPopovers(animated: false)

        let resolvedID: UUID? = targetID.flatMap { HomeFolderStore.shared.folder(withID: $0)?.id }
        if resolvedID == currentFolderID && direction != .none { return }

        let stageW = max(folderClipView.bounds.width, bounds.width)
        if direction == .none || stageW < 10 {
            currentFolderID = resolvedID
            syncFolderCells(animated: false)
            setNeedsLayout()
            layoutIfNeeded()
            return
        }

        // V189 (#18): Input lock during folder transition prevents rapid back-tap stalls.
        isNavigatingFolder = true
        backButton.isUserInteractionEnabled = false

        let outgoingSnapshot = folderStageView.snapshotView(afterScreenUpdates: false)
        outgoingSnapshot?.frame = folderStageView.frame
        if let outgoingSnapshot {
            folderClipView.addSubview(outgoingSnapshot)
        }

        currentFolderID = resolvedID
        syncFolderCells(animated: false, forceRecreate: true)
        setNeedsLayout()
        layoutIfNeeded()

        // Calm, composed horizontal shift (no jarring full-width spring fling!).
        let shift: CGFloat = min(stageW * 0.24, 180) * (direction == .push ? 1.0 : -1.0)
        folderStageView.layer.removeAllAnimations()
        folderStageView.transform = CGAffineTransform(translationX: shift, y: 0)
        folderStageView.alpha = 0.0

        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.folderStageView.transform = .identity
            self.folderStageView.alpha = 1.0
            outgoingSnapshot?.transform = CGAffineTransform(translationX: -shift * 0.65, y: 0)
            outgoingSnapshot?.alpha = 0.0
        } completion: { _ in
            outgoingSnapshot?.removeFromSuperview()
            self.folderStageView.transform = .identity
            self.folderStageView.alpha = 1.0
            self.isNavigatingFolder = false
            self.backButton.isUserInteractionEnabled = true
        }
    }

    /// V189 (#18): Smoothly updates & repositions folder cells without tearing down surviving cells!
    private func syncFolderCells(animated: Bool, forceRecreate: Bool = false, insertAfterID: UUID? = nil, newlyAddedIDs: [UUID] = []) {
        if let cid = currentFolderID, HomeFolderStore.shared.folder(withID: cid) == nil {
            currentFolderID = nil
        }

        if let cid = currentFolderID, HomeFolderStore.shared.folder(withID: cid) != nil {
            subfolderHeaderView.isHidden = false
            rebuildBreadcrumbs()
        } else {
            subfolderHeaderView.isHidden = true
            clearBreadcrumbs()
        }

        // If unpacking items directly next to their source folder, splice them right after it.
        if let afterID = insertAfterID, !newlyAddedIDs.isEmpty {
            let key = orderKey(for: currentFolderID)
            if var order = displayedOrderByParent[key], let idx = order.firstIndex(of: afterID) {
                let toInsert = newlyAddedIDs.filter { !order.contains($0) }
                order.insert(contentsOf: toInsert, at: min(order.count, idx + 1))
                displayedOrderByParent[key] = order
            }
        }

        if forceRecreate {
            for cell in folderCells { cell.removeFromSuperview() }
            folderCells.removeAll()
            cellByID.removeAll()
        }

        let items = orderedFolders(in: currentFolderID, appendNewIDs: newlyAddedIDs)
        let nextIDs = Set(items.map(\.id))

        // Capture outgoing cells so they fade/scale out smoothly while neighbors slide closed.
        var outgoing: [HomeFolderCellView] = []
        for (id, cell) in cellByID where !nextIDs.contains(id) {
            outgoing.append(cell)
        }
        for cell in outgoing {
            cellByID.removeValue(forKey: cell.folder.id)
            cell.isUserInteractionEnabled = false
            if !animated { cell.removeFromSuperview() }
        }

        var newlyCreated: [HomeFolderCellView] = []
        var nextCells: [HomeFolderCellView] = []
        for item in items {
            if let existing = cellByID[item.id] {
                existing.update(with: item)
                nextCells.append(existing)
            } else {
                let cell = makeFolderCell(for: item)
                folderStageView.addSubview(cell)
                cellByID[item.id] = cell
                nextCells.append(cell)
                newlyCreated.append(cell)
            }
        }
        folderCells = nextCells

        emptyStateLabel.text = emptyMessageForCurrentState()
        let showEmpty = items.isEmpty

        if animated {
            let targetFrames = computeCellFrames(count: folderCells.count, stageWidth: max(1, folderClipView.bounds.width))
            // Place brand-new cells directly at their destination slots before fading them in.
            UIView.performWithoutAnimation {
                for (i, cell) in folderCells.enumerated() where newlyCreated.contains(where: { $0 === cell }) {
                    if targetFrames.indices.contains(i) {
                        cell.frame = targetFrames[i]
                        cell.layoutIfNeeded()
                    }
                    cell.alpha = 0
                    cell.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
                }
                if showEmpty && emptyStateLabel.isHidden {
                    emptyStateLabel.alpha = 0
                    emptyStateLabel.isHidden = false
                }
            }
            setNeedsLayout()
            UIView.animate(withDuration: 0.32, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.06,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
                for cell in newlyCreated {
                    cell.alpha = 1
                    cell.transform = .identity
                }
                for cell in outgoing {
                    cell.alpha = 0
                    cell.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                }
                self.emptyStateLabel.alpha = showEmpty ? 1 : 0
            } completion: { _ in
                for cell in outgoing { cell.removeFromSuperview() }
                self.emptyStateLabel.isHidden = !showEmpty
            }
        } else {
            emptyStateLabel.isHidden = !showEmpty
            emptyStateLabel.alpha = showEmpty ? 1 : 0
            setNeedsLayout()
        }
    }

    private func makeFolderCell(for item: HomeFolderItem) -> HomeFolderCellView {
        let cell = HomeFolderCellView(folder: item)
        cell.onOpen = { [weak self] opened in
            self?.navigateToFolder(opened.id, direction: .push)
        }
        cell.onTapMenu = { [weak self] folder, anchorView in
            self?.presentFolderActionMenu(for: folder, anchorView: anchorView)
        }
        cell.onToggleFavorite = { [weak self] folder in
            guard let self else { return }
            _ = HomeFolderStore.shared.toggleFavorite(id: folder.id)
            // Keep order frozen unless filtered by `.favorites` (where un-favoriting slides it out smoothly).
            self.syncFolderCells(animated: true)
        }
        cell.canAcceptDrop = { draggedID, targetID in
            HomeFolderStore.shared.canMoveFolder(id: draggedID, into: targetID)
        }
        cell.onDropFolder = { [weak self] draggedID, targetID in
            guard let self else { return }
            if HomeFolderStore.shared.moveFolder(id: draggedID, into: targetID) {
                // Append dropped item to the end of target folder's frozen snapshot (if cached).
                let targetKey = self.orderKey(for: targetID)
                if var list = self.displayedOrderByParent[targetKey], !list.contains(draggedID) {
                    list.append(draggedID)
                    self.displayedOrderByParent[targetKey] = list
                }
                self.syncFolderCells(animated: true)
            }
        }
        return cell
    }

    // MARK: - V189 (#18): Breadcrumb Path (`Physik > Theorie > ...`)

    private func clearBreadcrumbs() {
        for v in breadcrumbViews { v.removeFromSuperview() }
        breadcrumbViews.removeAll()
    }

    private func rebuildBreadcrumbs() {
        clearBreadcrumbs()
        guard let cid = currentFolderID else { return }
        let chain = HomeFolderStore.shared.breadcrumbPath(for: cid)
        guard !chain.isEmpty else { return }
        let dark = traitCollection.userInterfaceStyle == .dark

        for (index, item) in chain.enumerated() {
            let isCurrent = (index == chain.count - 1)
            let crumb = HomeBreadcrumbButton(folderID: item.id, title: item.name, isCurrent: isCurrent, isDark: dark)
            crumb.onTap = { [weak self] targetID in
                guard let self, targetID != self.currentFolderID else { return }
                self.navigateToFolder(targetID, direction: .pop)
            }
            crumb.canAcceptDrop = { draggedID, targetID in
                HomeFolderStore.shared.canMoveFolder(id: draggedID, into: targetID)
            }
            crumb.onDropFolder = { [weak self] draggedID, targetID in
                guard let self else { return }
                if HomeFolderStore.shared.moveFolder(id: draggedID, into: targetID) {
                    let targetKey = self.orderKey(for: targetID)
                    if var list = self.displayedOrderByParent[targetKey], !list.contains(draggedID) {
                        list.append(draggedID)
                        self.displayedOrderByParent[targetKey] = list
                    }
                    self.syncFolderCells(animated: true)
                }
            }
            breadcrumbScrollView.addSubview(crumb)
            breadcrumbViews.append(crumb)

            if !isCurrent {
                let sepCfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
                let sep = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: sepCfg)?.withRenderingMode(.alwaysTemplate))
                sep.contentMode = .scaleAspectFit
                sep.tintColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.36 : 0.32)
                sep.isUserInteractionEnabled = false
                breadcrumbScrollView.addSubview(sep)
                breadcrumbViews.append(sep)
            }
        }
        layoutBreadcrumbs()
    }

    private func layoutBreadcrumbs() {
        let h = breadcrumbScrollView.bounds.height
        guard h > 4 else { return }
        var x: CGFloat = 0
        for view in breadcrumbViews {
            if let crumb = view as? HomeBreadcrumbButton {
                let w = ceil(crumb.intrinsicContentWidth)
                let ch: CGFloat = min(h, 32)
                crumb.frame = CGRect(x: x, y: round((h - ch) * 0.5), width: w, height: ch)
                x += w + 4
            } else {
                let sw: CGFloat = 10
                let sh: CGFloat = 13
                view.frame = CGRect(x: x, y: round((h - sh) * 0.5) + 0.5, width: sw, height: sh)
                x += sw + 4
            }
        }
        let contentW = max(x, breadcrumbScrollView.bounds.width)
        breadcrumbScrollView.contentSize = CGSize(width: x, height: h)
        if x > breadcrumbScrollView.bounds.width && contentW > 0 {
            breadcrumbScrollView.setContentOffset(CGPoint(x: x - breadcrumbScrollView.bounds.width, y: 0), animated: false)
        } else {
            breadcrumbScrollView.setContentOffset(.zero, animated: false)
        }
    }

    // MARK: - Modals & Action Menu

    private func presentFolderEditor(mode: HomeFolderEditorModalOverlay.Mode) {
        dismissPopovers(animated: false)
        activeFolderModal?.removeFromSuperview()

        let modal = HomeFolderEditorModalOverlay(frame: bounds, mode: mode)
        modal.presenterViewController = hostViewController ?? findNearestViewController()
        modal.onCancel = { [weak self, weak modal] in
            if self?.activeFolderModal === modal { self?.activeFolderModal = nil }
            modal?.dismissAnimated()
        }
        modal.onSave = { [weak self, weak modal] name, colorHex, iconName in
            guard let self else { return }
            if self.activeFolderModal === modal { self.activeFolderModal = nil }
            switch mode {
            case .create:
                let created = HomeFolderStore.shared.createFolder(
                    name: name,
                    colorHex: colorHex,
                    iconName: iconName,
                    parentID: self.currentFolderID
                )
                // Append to current level's frozen order without re-sorting live.
                let key = self.orderKey(for: self.currentFolderID)
                if var list = self.displayedOrderByParent[key], !list.contains(created.id) {
                    list.append(created.id)
                    self.displayedOrderByParent[key] = list
                }
                modal?.dismissAnimated { [weak self] in
                    self?.navigateToFolder(created.id, direction: .push)
                }
            case .edit(let existing):
                HomeFolderStore.shared.updateFolder(
                    id: existing.id,
                    name: name,
                    colorHex: colorHex,
                    iconName: iconName
                )
                modal?.dismissAnimated { [weak self] in
                    self?.syncFolderCells(animated: true)
                }
            }
        }
        addSubview(modal)
        activeFolderModal = modal
        modal.presentAnimated()
    }

    /// V189 (#18): Opens the empty `"Notizbuch erstellen"` modal matching `MoreTemplatesOverlayView` size.
    private func presentCreateNotebookModal() {
        dismissPopovers(animated: false)
        activeNotebookModal?.removeFromSuperview()
        let modal = HomeCreateNotebookModalOverlay(frame: bounds)
        modal.onClose = { [weak self, weak modal] in
            if self?.activeNotebookModal === modal { self?.activeNotebookModal = nil }
            modal?.dismissAnimated()
        }
        addSubview(modal)
        activeNotebookModal = modal
        modal.presentAnimated()
    }

    private func presentFolderActionMenu(for folder: HomeFolderItem, anchorView: UIView) {
        dismissPopovers(animated: false)
        let anchor = anchorView.convert(anchorView.bounds, to: self)
        let hasChildren = HomeFolderStore.shared.childCount(of: folder.id) > 0
        let canPaste = HomeFolderStore.shared.hasCopiedFolder
        let menu = HomeFolderActionMenuOverlay(
            frame: bounds,
            folder: folder,
            anchorRect: anchor,
            hasChildren: hasChildren,
            canPaste: canPaste
        )
        menu.onLiveRename = { [weak self] newName in
            guard let self else { return }
            HomeFolderStore.shared.renameFolder(id: folder.id, to: newName)
            if let fresh = HomeFolderStore.shared.folder(withID: folder.id),
               let cell = self.cellByID[folder.id] {
                cell.update(with: fresh)
            }
        }
        menu.onEdit = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                guard let latest = HomeFolderStore.shared.folder(withID: folder.id) else { return }
                self?.presentFolderEditor(mode: .edit(latest))
            }
        }
        menu.onUnpack = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                guard let self else { return }
                let movedIDs = HomeFolderStore.shared.unpackFolderContents(id: folder.id)
                if !movedIDs.isEmpty {
                    self.syncFolderCells(animated: true, insertAfterID: folder.id, newlyAddedIDs: movedIDs)
                }
            }
        }
        menu.onCopy = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            let latestName = HomeFolderStore.shared.folder(withID: folder.id)?.name ?? folder.name
            HomeFolderStore.shared.copyFolder(id: folder.id)
            menu?.dismissAnimated { [weak self] in
                self?.showToast("„\(latestName)“ kopiert")
            }
        }
        menu.onPaste = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            let targetName = HomeFolderStore.shared.folder(withID: folder.id)?.name ?? folder.name
            menu?.dismissAnimated { [weak self] in
                guard let self else { return }
                if let pasted = HomeFolderStore.shared.pasteCopiedFolder(into: folder.id) {
                    let targetKey = self.orderKey(for: folder.id)
                    if var list = self.displayedOrderByParent[targetKey], !list.contains(pasted.id) {
                        list.append(pasted.id)
                        self.displayedOrderByParent[targetKey] = list
                    }
                    self.showToast("In „\(targetName)“ eingefügt")
                }
            }
        }
        menu.onDelete = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                self?.confirmDeleteFolder(id: folder.id)
            }
        }
        menu.onDismiss = { [weak self, weak menu] in
            if self?.activeFolderMenu === menu {
                self?.activeFolderMenu = nil
                self?.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated()
        }
        addSubview(menu)
        activeFolderMenu = menu
        activeFolderMenuAnchor = anchorView
        menu.presentAnimated()
    }

    private func confirmDeleteFolder(id: UUID) {
        guard let item = HomeFolderStore.shared.folder(withID: id) else { return }
        let descendants = HomeFolderStore.shared.totalDescendantCount(of: id)
        let message: String
        if descendants == 0 {
            message = "Möchtest du den Ordner „\(item.name)“ wirklich löschen?"
        } else if descendants == 1 {
            message = "„\(item.name)“ enthält 1 Unterordner, der ebenfalls gelöscht wird."
        } else {
            message = "„\(item.name)“ enthält \(descendants) Unterordner, die ebenfalls gelöscht werden."
        }
        let alert = UIAlertController(title: "In den Papierkorb", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            HomeFolderStore.shared.deleteFolderRecursively(id: id)
            self.syncFolderCells(animated: true)
        })
        (hostViewController ?? findNearestViewController())?.present(alert, animated: true)
    }

    private func showToast(_ text: String) {
        toastWorkItem?.cancel()
        toastLabel.text = text
        setNeedsLayout()
        layoutIfNeeded()
        toastLabel.layer.removeAllAnimations()
        toastLabel.transform = CGAffineTransform(translationX: 0, y: 10)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.toastLabel.alpha = 1
            self.toastLabel.transform = .identity
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
                self.toastLabel.alpha = 0
                self.toastLabel.transform = CGAffineTransform(translationX: 0, y: 6)
            }
        }
        toastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: item)
    }

    private func findNearestViewController() -> UIViewController? {
        var r: UIResponder? = next
        while let current = r {
            if let vc = current as? UIViewController { return vc }
            r = current.next
        }
        return window?.rootViewController
    }

    // MARK: - Layout

    private func computeGridMetrics(for stageWidth: CGFloat) -> (cols: Int, sidePad: CGFloat, colGap: CGFloat, rowGap: CGFloat, cellW: CGFloat, cellH: CGFloat, gridTop: CGFloat) {
        let sidePad: CGFloat = stageWidth >= 900 ? 46 : (stageWidth >= 660 ? 32 : 20)
        let innerW = max(120, stageWidth - sidePad * 2)
        let cols: Int
        if innerW >= 960 { cols = 6 }
        else if innerW >= 740 { cols = 5 }
        else if innerW >= 520 { cols = 4 }
        else if innerW >= 340 { cols = 3 }
        else { cols = 2 }
        let colGap: CGFloat = stageWidth >= 700 ? 22 : 14
        let rowGap: CGFloat = 22
        let cellW = floor((innerW - CGFloat(cols - 1) * colGap) / CGFloat(cols))
        let clampedW = max(108, min(176, cellW))
        let cellH = round(clampedW * 0.98 + 20)
        // V189 (#18): Extra top breathing room inside `subfolderHeaderView` so `GlassBackButton` is NEVER clipped!
        let gridTop: CGFloat = subfolderHeaderView.isHidden ? 10 : 66
        return (cols, sidePad, colGap, rowGap, clampedW, cellH, gridTop)
    }

    private func computeCellFrames(count: Int, stageWidth: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let m = computeGridMetrics(for: stageWidth)
        let usedW = CGFloat(m.cols) * m.cellW + CGFloat(m.cols - 1) * m.colGap
        let originX = round((stageWidth - usedW) * 0.5)
        var frames: [CGRect] = []
        frames.reserveCapacity(count)
        for i in 0..<count {
            let r = i / m.cols
            let c = i % m.cols
            frames.append(CGRect(
                x: originX + CGFloat(c) * (m.cellW + m.colGap),
                y: m.gridTop + CGFloat(r) * (m.cellH + m.rowGap),
                width: m.cellW,
                height: m.cellH
            ))
        }
        return frames
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }

        scrollView.frame = bounds
        let topSafe = safeAreaInsets.top
        let botSafe = safeAreaInsets.bottom

        // Generous upper aerial-ocean-waves header band showcasing the Liquid Glass cursive title.
        let compact = h < 660
        let headerH = round(max(compact ? 250 : 300, min(compact ? 310 : 372, h * 0.37))) + topSafe
        let extH: CGFloat = 620
        headerExtensionView.frame = CGRect(x: 0, y: -extH, width: w, height: extH)
        headerExtensionView.waveOriginPt = CGPoint(x: 0, y: -extH)

        headerBandView.frame = CGRect(x: 0, y: 0, width: w, height: headerH)
        headerOceanView.frame = headerBandView.bounds
        headerOceanView.waveOriginPt = .zero

        // Title spans cleanly across header width; align its wave refraction coordinates pixel-exact!
        let titleMaxW = min(w - 40, 860)
        let titleH = round(max(96, min(176, titleMaxW * 0.21)))
        let bodyCenterY = topSafe + (headerH - topSafe) * 0.42
        titleHost.frame = CGRect(
            x: round((w - titleMaxW) * 0.5),
            y: round(bodyCenterY - titleH * 0.5),
            width: titleMaxW,
            height: titleH
        )
        titleHost.waveOriginInHeader = titleHost.frame.origin

        subtitleLabel.frame = CGRect(x: 24, y: titleHost.frame.maxY + 2, width: w - 48, height: 22)

        // Tidy centered improvised "Öffnen" button at the lower edge of the ocean wave header.
        let openW: CGFloat = 114
        let openH: CGFloat = 36
        openButton.frame = CGRect(
            x: round((w - openW) * 0.5),
            y: min(headerH - openH - 16, subtitleLabel.frame.maxY + 14),
            width: openW,
            height: openH
        )

        let px = 1.0 / max(1, traitCollection.displayScale)
        headerDivider.frame = CGRect(x: 0, y: headerH - px, width: w, height: px)

        // Lower murky sage-green -> gray irregular slime-drip overlay starts right at `headerH`.
        slimeBackdropView.frame = CGRect(x: 0, y: headerH, width: w, height: HomeSlimeBackdropView.transitionHeightPt)

        // Lower toolbar row: "Dokumente" on the left, Filter + [Neu | Einstellungen] on the right.
        let sidePad: CGFloat = w >= 900 ? 46 : (w >= 660 ? 32 : 20)
        let toolbarY = headerH + 22
        let pillH: CGFloat = 42

        let filterFitW = filterButton.preferredWidth
        let newFitW = newButton.preferredWidth
        let settingsW: CGFloat = 44
        let actionsW = newFitW + 1 + settingsW
        let pillGap: CGFloat = 10

        actionsPillContainer.frame = CGRect(x: w - sidePad - actionsW, y: toolbarY, width: actionsW, height: pillH)
        actionsGlassView?.frame = actionsPillContainer.bounds
        newButton.frame = CGRect(x: 0, y: 0, width: newFitW, height: pillH)
        actionsDivider.frame = CGRect(x: newFitW, y: 9, width: 0.75, height: pillH - 18)
        settingsButton.frame = CGRect(x: newFitW + 1, y: 0, width: settingsW, height: pillH)

        filterPillContainer.frame = CGRect(
            x: actionsPillContainer.frame.minX - pillGap - filterFitW,
            y: toolbarY,
            width: filterFitW,
            height: pillH
        )
        filterGlassView?.frame = filterPillContainer.bounds
        filterButton.frame = filterPillContainer.bounds

        let headingMaxW = max(80, filterPillContainer.frame.minX - sidePad - 12)
        documentsHeadingLabel.frame = CGRect(x: sidePad, y: toolbarY, width: headingMaxW, height: pillH)

        // Folder clip & stage below toolbar (extra top offset avoids touching pills).
        let stageTop = toolbarY + pillH + 10
        let cellFrames = computeCellFrames(count: folderCells.count, stageWidth: w)
        let m = computeGridMetrics(for: w)

        let gridBottom = cellFrames.last?.maxY ?? (m.gridTop + 140)
        let minStageH = max(280, h - stageTop - botSafe)
        let stageH = max(minStageH, gridBottom + 60 + botSafe)

        folderClipView.frame = CGRect(x: 0, y: stageTop, width: w, height: stageH)
        if !isNavigatingFolder {
            folderStageView.frame = folderClipView.bounds
        }

        // Subfolder header: generous 56 pt height + 8 pt top inset so `GlassBackButton` (38×38) is NEVER clipped!
        let subHeaderH: CGFloat = 56
        subfolderHeaderView.frame = CGRect(x: sidePad, y: 0, width: max(120, w - sidePad * 2), height: subHeaderH)
        let backSide: CGFloat = 38
        backButton.frame = CGRect(x: 0, y: round((subHeaderH - backSide) * 0.5), width: backSide, height: backSide)
        let crumbX = backButton.frame.maxX + 12
        breadcrumbScrollView.frame = CGRect(
            x: crumbX,
            y: round((subHeaderH - 36) * 0.5),
            width: max(40, subfolderHeaderView.bounds.width - crumbX),
            height: 36
        )
        layoutBreadcrumbs()

        for (i, cell) in folderCells.enumerated() where cellFrames.indices.contains(i) {
            cell.frame = cellFrames[i]
        }

        emptyStateLabel.frame = CGRect(x: 32, y: m.gridTop + 52, width: w - 64, height: 48)

        let totalContentH = max(h + 1, stageTop + stageH)
        contentView.frame = CGRect(x: 0, y: 0, width: w, height: totalContentH)
        scrollView.contentSize = CGSize(width: w, height: totalContentH)

        // Keep open overlays positioned cleanly across layout / rotation changes.
        if let f = activeFilterPopover {
            f.frame = bounds
            f.anchorRect = filterPillContainer.convert(filterPillContainer.bounds, to: self)
            f.setNeedsLayout()
        }
        if let n = activeNewPopover {
            n.frame = bounds
            n.anchorRect = newButton.convert(newButton.bounds, to: self)
            n.setNeedsLayout()
        }
        if let menu = activeFolderMenu, let anchor = activeFolderMenuAnchor, anchor.window != nil {
            menu.frame = bounds
            menu.anchorRect = anchor.convert(anchor.bounds, to: self)
            menu.setNeedsLayout()
        }
        activeFolderModal?.frame = bounds
        activeNotebookModal?.frame = bounds

        // Toast badge bottom-center
        let toastFit = toastLabel.sizeThatFits(CGSize(width: w - 64, height: 34))
        let tw = min(w - 48, ceil(toastFit.width) + 28)
        let th: CGFloat = 32
        toastLabel.frame = CGRect(x: round((w - tw) * 0.5), y: h - botSafe - th - 26, width: tw, height: th)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if let f = activeFilterPopover {
            f.anchorRect = filterPillContainer.convert(filterPillContainer.bounds, to: self)
            f.setNeedsLayout()
        }
        if let n = activeNewPopover {
            n.anchorRect = newButton.convert(newButton.bounds, to: self)
            n.setNeedsLayout()
        }
        if let menu = activeFolderMenu, let anchor = activeFolderMenuAnchor, anchor.window != nil {
            menu.anchorRect = anchor.convert(anchor.bounds, to: self)
            menu.setNeedsLayout()
        }
    }

    // MARK: - UIDropInteractionDelegate (Drop onto Back Button -> Move to Parent Folder)

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        currentFolderID != nil &&
        session.localDragSession != nil &&
        session.hasItemsConforming(toTypeIdentifiers: [HomeFolderCellView.dragTypeIdentifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let cid = currentFolderID,
              let draggedID = session.items.first?.localObject as? UUID else {
            setBackDropActive(false)
            return UIDropProposal(operation: .forbidden)
        }
        let targetParent = HomeFolderStore.shared.folder(withID: cid)?.parentID
        guard HomeFolderStore.shared.canMoveFolder(id: draggedID, into: targetParent) else {
            setBackDropActive(false)
            return UIDropProposal(operation: .forbidden)
        }
        setBackDropActive(true)
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        setBackDropActive(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        setBackDropActive(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        setBackDropActive(false)
        guard let cid = currentFolderID,
              let draggedID = session.items.first?.localObject as? UUID else { return }
        let targetParent = HomeFolderStore.shared.folder(withID: cid)?.parentID
        if HomeFolderStore.shared.moveFolder(id: draggedID, into: targetParent) {
            HomePencilHaptics.confirmImpact(in: backButton)
            let targetKey = orderKey(for: targetParent)
            if var list = displayedOrderByParent[targetKey], !list.contains(draggedID) {
                list.append(draggedID)
                displayedOrderByParent[targetKey] = list
            }
            syncFolderCells(animated: true)
        }
    }

    private func setBackDropActive(_ active: Bool) {
        guard isBackDropActive != active else { return }
        isBackDropActive = active
        if active { HomePencilHaptics.hoverEntered(in: backButton) }
        UIView.animate(withDuration: 0.14) {
            self.backButton.transform = active ? CGAffineTransform(scaleX: 1.14, y: 1.14) : .identity
            self.backButton.alpha = active ? 0.65 : 1.0
        }
    }

    // MARK: - Public Hooks

    func replayTitleWriteAnimation() {
        layoutIfNeeded()
        titleHost.replayWriteAnimation()
    }

    func prepareForTitleWriteAnimation() {
        titleHost.prepareBlankForAnimation()
    }

    /// V189 (#22): Re-applies the persisted `Sortieren nach` order ONLY when opening the Home Screen
    /// (at launch and whenever returning from the Editor). Never called on live folder mutations!
    func applySortOnHomeOpen() {
        selectedSort = HomeDocumentSort.persisted
        displayedOrderByParent.removeAll()
        syncFolderCells(animated: false, forceRecreate: true)
    }

    /// Always resets Filter back to `"Alle"` when returning to Home, while preserving `Sortieren nach`.
    func resetFilterToDefault() {
        selectedFilter = .all
        filterButton.setTitle(HomeDocumentFilter.all.rawValue)
        filterButton.accessibilityLabel = "Filter: \(HomeDocumentFilter.all.rawValue)"
        applySortOnHomeOpen()
        setNeedsLayout()
    }

    func dismissPopovers(animated: Bool = false) {
        if let f = activeFilterPopover {
            activeFilterPopover = nil
            if animated { f.dismissAnimated() } else { f.removeFromSuperview() }
        }
        if let n = activeNewPopover {
            activeNewPopover = nil
            if animated { n.dismissAnimated() } else { n.removeFromSuperview() }
        }
        if let m = activeFolderMenu {
            activeFolderMenu = nil
            activeFolderMenuAnchor = nil
            if animated { m.dismissAnimated() } else { m.removeFromSuperview() }
        }
    }

    // MARK: - Actions

    @objc private func documentsHeadingTapped() {
        guard currentFolderID != nil, !isNavigatingFolder else { return }
        HomePencilHaptics.tap(in: documentsHeadingLabel)
        navigateToFolder(nil, direction: .pop)
    }

    @objc private func handleHeadingHover(_ g: UIHoverGestureRecognizer) {
        guard currentFolderID != nil else {
            if isHeadingHovered {
                isHeadingHovered = false
                documentsHeadingLabel.alpha = 1.0
            }
            return
        }
        let now = (g.state == .began || g.state == .changed)
        if now && !isHeadingHovered { HomePencilHaptics.hoverEntered(in: documentsHeadingLabel) }
        isHeadingHovered = now
        UIView.animate(withDuration: 0.14) {
            self.documentsHeadingLabel.alpha = now ? 0.68 : 1.0
        }
    }

    @objc private func backTapped() {
        guard let cid = currentFolderID, !isNavigatingFolder else { return }
        HomePencilHaptics.tap(in: backButton)
        let parent = HomeFolderStore.shared.folder(withID: cid)?.parentID
        navigateToFolder(parent, direction: .pop)
    }

    @objc private func handleOpenHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isOpenButtonHovered { HomePencilHaptics.hoverEntered(in: openButton) }
        isOpenButtonHovered = now
        UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.updateOpenButtonColors()
            if !self.openButton.isHighlighted {
                self.openButton.transform = now ? CGAffineTransform(scaleX: 1.04, y: 1.04) : .identity
            }
        }
    }

    @objc private func openPressChanged() {
        let down = openButton.isHighlighted
        UIView.animate(withDuration: down ? 0.06 : 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.updateOpenButtonColors()
            self.openButton.transform = down
                ? CGAffineTransform(scaleX: 0.94, y: 0.94)
                : (self.isOpenButtonHovered ? CGAffineTransform(scaleX: 1.04, y: 1.04) : .identity)
        }
    }

    @objc private func openTapped() {
        dismissPopovers(animated: false)
        HomePencilHaptics.confirmImpact(in: openButton)
        onOpenEditor?(openButton)
    }

    @objc private func filterTapped() {
        HomePencilHaptics.tap(in: filterButton)
        if let existing = activeFilterPopover {
            activeFilterPopover = nil
            existing.dismissAnimated()
            return
        }
        dismissPopovers(animated: false)
        let anchor = filterPillContainer.convert(filterPillContainer.bounds, to: self)
        let pop = HomeFilterPopoverOverlay(
            frame: bounds,
            anchorRect: anchor,
            selectedFilter: selectedFilter,
            selectedSort: selectedSort
        )
        pop.onSelectFilter = { [weak self, weak pop] choice in
            guard let self else { return }
            self.selectedFilter = choice
            self.filterButton.setTitle(choice.rawValue)
            self.filterButton.accessibilityLabel = "Filter: \(choice.rawValue)"
            self.syncFolderCells(animated: true)
            self.setNeedsLayout()
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.layoutIfNeeded()
            }
            if self.activeFilterPopover === pop { self.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        pop.onSelectSort = { [weak self, weak pop] sort in
            guard let self else { return }
            // V189 (#22): Persist selection immediately, do NOT re-sort live!
            // The chosen sort order takes effect the next time the Home Screen is opened.
            self.selectedSort = sort
            HomeDocumentSort.persisted = sort
            if self.activeFilterPopover === pop { self.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        pop.onDismiss = { [weak self, weak pop] in
            if self?.activeFilterPopover === pop { self?.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        addSubview(pop)
        activeFilterPopover = pop
        pop.presentAnimated()
    }

    @objc private func newTapped() {
        HomePencilHaptics.tap(in: newButton)
        if let existing = activeNewPopover {
            activeNewPopover = nil
            existing.dismissAnimated()
            return
        }
        dismissPopovers(animated: false)
        let anchor = newButton.convert(newButton.bounds, to: self)
        let pop = HomeNewItemPopoverOverlay(frame: bounds, anchorRect: anchor)
        pop.onSelectNotebook = { [weak self, weak pop] in
            if self?.activeNewPopover === pop { self?.activeNewPopover = nil }
            pop?.dismissAnimated { [weak self] in
                self?.presentCreateNotebookModal()
            }
        }
        pop.onSelectFolder = { [weak self, weak pop] in
            if self?.activeNewPopover === pop { self?.activeNewPopover = nil }
            pop?.dismissAnimated { [weak self] in
                self?.presentFolderEditor(mode: .create)
            }
        }
        pop.onDismiss = { [weak self, weak pop] in
            if self?.activeNewPopover === pop { self?.activeNewPopover = nil }
            pop?.dismissAnimated()
        }
        addSubview(pop)
        activeNewPopover = pop
        pop.presentAnimated()
    }

    @objc private func settingsTapped() {
        dismissPopovers(animated: false)
        HomePencilHaptics.tap(in: settingsButton)
        onTapSettings?()
    }
}

// MARK: - V189 (#18): Interactive Breadcrumb Segment (`Physik > Theorie`) with Drop + Hover Support

private final class HomeBreadcrumbButton: UIControl, UIDropInteractionDelegate {
    let folderID: UUID
    private let isCurrent: Bool
    private let label = UILabel()
    private var isHovered = false
    private var isDropActive = false

    var onTap: ((UUID) -> Void)?
    var canAcceptDrop: ((UUID, UUID) -> Bool)?
    var onDropFolder: ((UUID, UUID) -> Void)?

    var intrinsicContentWidth: CGFloat {
        let fit = label.sizeThatFits(CGSize(width: 240, height: 28))
        return min(220, ceil(fit.width) + 12)
    }

    init(folderID: UUID, title: String, isCurrent: Bool, isDark: Bool) {
        self.folderID = folderID
        self.isCurrent = isCurrent
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous

        label.text = title
        label.font = isCurrent ? AppTheme.futuraDemi(17.5) : AppTheme.futuraMedium(16.5)
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        label.textColor = isCurrent
            ? (isDark ? UIColor(white: 0.96, alpha: 1) : UIColor(white: 0.11, alpha: 1))
            : (isDark ? UIColor.white.withAlphaComponent(0.60) : UIColor.black.withAlphaComponent(0.52))
        addSubview(label)

        if !isCurrent {
            addTarget(self, action: #selector(tapped), for: .touchUpInside)
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
            addInteraction(UIDropInteraction(delegate: self))
            accessibilityLabel = "Ordner \(title) öffnen"
        } else {
            isUserInteractionEnabled = false
            accessibilityLabel = title
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(folderID:title:isCurrent:isDark:)") }

    override var isHighlighted: Bool {
        didSet { updateHighlight(animated: !isHighlighted) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 6, dy: 0)
    }

    @objc private func tapped() {
        HomePencilHaptics.tap(in: self)
        onTap?(folderID)
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        updateHighlight(animated: true)
    }

    private func updateHighlight(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        if isDropActive {
            bg = AppTheme.penSelection.withAlphaComponent(0.24)
        } else if isHighlighted {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.18 : 0.12)
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.06)
        } else {
            bg = .clear
        }
        let apply = { self.backgroundColor = bg }
        if animated {
            UIView.animate(withDuration: 0.12, animations: apply)
        } else {
            apply()
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        !isCurrent && session.localDragSession != nil &&
        session.hasItemsConforming(toTypeIdentifiers: [HomeFolderCellView.dragTypeIdentifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let draggedID = session.items.first?.localObject as? UUID,
              canAcceptDrop?(draggedID, folderID) == true else {
            isDropActive = false
            updateHighlight(animated: true)
            return UIDropProposal(operation: .forbidden)
        }
        if !isDropActive { HomePencilHaptics.hoverEntered(in: self) }
        isDropActive = true
        updateHighlight(animated: true)
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        isDropActive = false
        updateHighlight(animated: true)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        isDropActive = false
        updateHighlight(animated: true)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        isDropActive = false
        updateHighlight(animated: true)
        guard let draggedID = session.items.first?.localObject as? UUID else { return }
        HomePencilHaptics.confirmImpact(in: self)
        onDropFolder?(draggedID, folderID)
    }
}

// MARK: - Elongated Icon + Text Button (Filter & Neu) with Pencil Pro Hover + Haptics

private final class HomeLabeledIconButton: UIControl {
    private let assetName: String
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let highlightLayer = UIView()
    private var isHovered = false

    var preferredWidth: CGFloat {
        let txtW = ceil(titleLabel.sizeThatFits(CGSize(width: 180, height: 24)).width)
        return max(78, 14 + 19 + 7 + txtW + 15)
    }

    init(assetName: String, title: String) {
        self.assetName = assetName
        super.init(frame: .zero)
        backgroundColor = .clear
        layer.cornerRadius = 21
        layer.cornerCurve = .continuous
        clipsToBounds = true

        highlightLayer.isUserInteractionEnabled = false
        highlightLayer.backgroundColor = .clear
        addSubview(highlightLayer)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(.alwaysOriginal)
        addSubview(iconView)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(14.0)
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:title:)") }

    func setTitle(_ title: String) {
        titleLabel.text = title
        setNeedsLayout()
    }

    override var isHighlighted: Bool {
        didSet { updateState(animated: !isHighlighted) }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        updateState(animated: true)
    }

    func refreshTheme() {
        titleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(.alwaysOriginal)
        updateState(animated: false)
    }

    private func updateState(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        if isHighlighted {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.18 : 0.11)
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.055)
        } else {
            bg = .clear
        }
        let sc: CGFloat = isHighlighted ? 0.95 : (isHovered ? 1.03 : 1.0)
        let apply = {
            self.highlightLayer.backgroundColor = bg
            self.iconView.transform = CGAffineTransform(scaleX: sc, y: sc)
        }
        if animated {
            UIView.animate(withDuration: 0.13, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
        let iconSide: CGFloat = 19
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        iconView.center = CGPoint(x: 14 + iconSide * 0.5, y: bounds.midY)
        let textX = 14 + iconSide + 7
        titleLabel.frame = CGRect(x: textX, y: 0, width: max(10, bounds.width - textX - 12), height: bounds.height)
    }
}

// MARK: - Square Icon Button (Einstellungen) with Pencil Pro Hover + Haptics

private final class HomeSquareIconButton: UIControl {
    private let assetName: String
    private let tintWithInk: Bool
    private let iconView = UIImageView()
    private let highlightLayer = UIView()
    private var isHovered = false

    init(assetName: String, tintWithInk: Bool) {
        self.assetName = assetName
        self.tintWithInk = tintWithInk
        super.init(frame: .zero)
        backgroundColor = .clear
        layer.cornerRadius = 21
        layer.cornerCurve = .continuous
        clipsToBounds = true

        highlightLayer.isUserInteractionEnabled = false
        addSubview(highlightLayer)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:tintWithInk:)") }

    override var isHighlighted: Bool {
        didSet { updateState(animated: !isHighlighted) }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        updateState(animated: true)
    }

    func refreshTheme() {
        let mode: UIImage.RenderingMode = tintWithInk ? .alwaysTemplate : .alwaysOriginal
        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(mode)
        if tintWithInk {
            iconView.tintColor = AppTheme.ink.resolvedColor(with: traitCollection)
        }
        updateState(animated: false)
    }

    private func updateState(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        if isHighlighted {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.18 : 0.11)
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.055)
        } else {
            bg = .clear
        }
        let sc: CGFloat = isHighlighted ? 0.90 : (isHovered ? 1.08 : 1.0)
        let apply = {
            self.highlightLayer.backgroundColor = bg
            self.iconView.transform = CGAffineTransform(scaleX: sc, y: sc)
        }
        if animated {
            UIView.animate(withDuration: 0.13, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
        let iconSide: CGFloat = 20
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        iconView.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

// MARK: - V189 (#10 & #22): Functional Filter + Persistent Open-Only "Sortieren nach" Popover

private final class HomeFilterPopoverOverlay: UIView {
    var onSelectFilter: ((HomeDocumentFilter) -> Void)?
    var onSelectSort: ((HomeDocumentSort) -> Void)?
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private let filterHeading = UILabel()
    private var filterRows: [(HomeDocumentFilter, HomeFilterRowButton)] = []
    private let sectionDivider = UIView()
    private let sortHeading = UILabel()
    private var sortRows: [(HomeDocumentSort, HomeFilterRowButton)] = []

    init(frame: CGRect, anchorRect: CGRect, selectedFilter: HomeDocumentFilter, selectedSort: HomeDocumentSort) {
        self.anchorRect = anchorRect
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissTapped)))
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        filterHeading.text = "FILTER"
        filterHeading.font = AppTheme.futuraDemi(11.0)
        filterHeading.textColor = AppTheme.muted
        bubble.contentView.addSubview(filterHeading)

        for choice in HomeDocumentFilter.allCases {
            let row = HomeFilterRowButton(title: choice.rawValue, isSelected: choice == selectedFilter)
            row.addAction(UIAction { [weak self] _ in
                HomePencilHaptics.tap(in: row)
                self?.onSelectFilter?(choice)
            }, for: .touchUpInside)
            bubble.contentView.addSubview(row)
            filterRows.append((choice, row))
        }

        sectionDivider.backgroundColor = AppTheme.border
        bubble.contentView.addSubview(sectionDivider)

        sortHeading.text = "SORTIEREN NACH"
        sortHeading.font = AppTheme.futuraDemi(11.0)
        sortHeading.textColor = AppTheme.muted
        bubble.contentView.addSubview(sortHeading)

        for sort in HomeDocumentSort.allCases {
            let row = HomeFilterRowButton(title: sort.rawValue, isSelected: sort == selectedSort)
            row.addAction(UIAction { [weak self] _ in
                HomePencilHaptics.tap(in: row)
                self?.onSelectSort?(sort)
            }, for: .touchUpInside)
            bubble.contentView.addSubview(row)
            sortRows.append((sort, row))
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:anchorRect:selectedFilter:selectedSort:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds

        let popW: CGFloat = 224
        let padX: CGFloat = 10
        let rowH: CGFloat = 38
        let headH: CGFloat = 22
        let filterCount = CGFloat(filterRows.count)
        let sortCount = CGFloat(sortRows.count)
        let bodyH: CGFloat = 10 + headH + filterCount * rowH + 14 + headH + sortCount * rowH + 10
        let popH = bodyH + 12

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y = min(bounds.height - popH - 16, round(anchorRect.maxY + 8))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        var cy: CGFloat = 10
        filterHeading.frame = CGRect(x: padX + 10, y: cy, width: popW - (padX + 10) * 2, height: headH)
        cy += headH
        for (_, row) in filterRows {
            row.frame = CGRect(x: padX, y: cy, width: popW - padX * 2, height: rowH)
            cy += rowH
        }
        sectionDivider.frame = CGRect(x: padX + 8, y: cy + 6, width: popW - (padX + 8) * 2, height: 0.7)
        cy += 14
        sortHeading.frame = CGRect(x: padX + 10, y: cy, width: popW - (padX + 10) * 2, height: headH)
        cy += headH
        for (_, row) in sortRows {
            row.frame = CGRect(x: padX, y: cy, width: popW - padX * 2, height: rowH)
            cy += rowH
        }
    }

    func presentAnimated() {
        setNeedsLayout()
        layoutIfNeeded()
        bubble.pinAnimationToPointer()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0.08,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    @objc private func dismissTapped() { onDismiss?() }
}

private final class HomeFilterRowButton: UIControl {
    private let titleLabel = UILabel()
    private let checkView = UIImageView()
    private var isHovered = false
    private let selectedState: Bool

    init(title: String, isSelected: Bool) {
        self.selectedState = isSelected
        super.init(frame: .zero)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous

        titleLabel.text = title
        titleLabel.font = isSelected ? AppTheme.futuraDemi(14.5) : AppTheme.futuraMedium(14.5)
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let cfg = UIImage.SymbolConfiguration(pointSize: 13.0, weight: .bold)
        checkView.image = UIImage(systemName: "checkmark", withConfiguration: cfg)?.withRenderingMode(.alwaysTemplate)
        checkView.tintColor = AppTheme.penSelection
        checkView.contentMode = .scaleAspectFit
        checkView.isHidden = !isSelected
        checkView.isUserInteractionEnabled = false
        addSubview(checkView)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:isSelected:)") }

    override var isHighlighted: Bool { didSet { refresh() } }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        refresh()
    }

    private func refresh() {
        let dark = traitCollection.userInterfaceStyle == .dark
        titleLabel.textColor = selectedState
            ? AppTheme.penSelection
            : AppTheme.ink.resolvedColor(with: traitCollection)
        if isHighlighted {
            backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.16 : 0.10)
        } else if isHovered {
            backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.09 : 0.055)
        } else {
            backgroundColor = .clear
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let checkSide: CGFloat = 15
        checkView.frame = CGRect(x: bounds.width - 12 - checkSide, y: round((bounds.height - checkSide) * 0.5),
                                 width: checkSide, height: checkSide)
        titleLabel.frame = CGRect(x: 12, y: 0, width: max(20, checkView.frame.minX - 18), height: bounds.height)
    }
}

// MARK: - V189 (#19): 3-Column "Neu" Speech-Bubble Popover
// • Explicit exception: NO Liquid Glass `✕` close button!
// • Refined, smooth spring appear & gentle fade-scale disappear animations + Pencil Pro hover/haptics.

private final class HomeNewItemPopoverOverlay: UIView {
    var onSelectNotebook: (() -> Void)?
    var onSelectFolder: (() -> Void)?
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private enum ActionKind { case notebook, folder, placeholder }
    private struct GridEntry {
        let title: String
        let assetName: String
        let kind: ActionKind
    }

    private static let featuredEntries: [GridEntry] = [
        GridEntry(title: "Notizbuch", assetName: "B01NotizbuchColor", kind: .notebook),
        GridEntry(title: "Ordner",    assetName: "B02OrdnerColor",    kind: .folder),
    ]

    private static let secondaryEntries: [GridEntry] = [
        GridEntry(title: "Whiteboard", assetName: "B03WhiteboardColor", kind: .placeholder),
        GridEntry(title: "Quicknote",  assetName: "B01QuicknoteColor",  kind: .placeholder),
        GridEntry(title: "Import",     assetName: "B02ImportColor",     kind: .placeholder),
        GridEntry(title: "Chat",       assetName: "B04ChatColor",       kind: .placeholder),
        GridEntry(title: "Kalender",   assetName: "B04KalenderColor",   kind: .placeholder),
    ]

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private var featuredButtons: [HomeNewGridTileButton] = []
    private var secondaryButtons: [HomeNewGridTileButton] = []

    init(frame: CGRect, anchorRect: CGRect) {
        self.anchorRect = anchorRect
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissTapped)))
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        for entry in Self.featuredEntries {
            let tile = HomeNewGridTileButton(title: entry.title, assetName: entry.assetName, featured: true)
            tile.accessibilityLabel = entry.title
            switch entry.kind {
            case .notebook:
                tile.addTarget(self, action: #selector(notebookTapped), for: .touchUpInside)
            case .folder:
                tile.addTarget(self, action: #selector(folderTapped), for: .touchUpInside)
            case .placeholder:
                tile.addTarget(self, action: #selector(otherItemTapped), for: .touchUpInside)
            }
            bubble.contentView.addSubview(tile)
            featuredButtons.append(tile)
        }

        for entry in Self.secondaryEntries {
            let tile = HomeNewGridTileButton(title: entry.title, assetName: entry.assetName, featured: false)
            tile.accessibilityLabel = entry.title
            tile.addTarget(self, action: #selector(otherItemTapped), for: .touchUpInside)
            bubble.contentView.addSubview(tile)
            secondaryButtons.append(tile)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:anchorRect:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds

        // Clean compact padding — NO top close button row (`V189 #19` exception).
        let cols = 3
        let padH: CGFloat = 14
        let colGap: CGFloat = 8
        let rowGap: CGFloat = 10
        let tileW: CGFloat = 88
        let tileH: CGFloat = 84
        let featuredH: CGFloat = 102
        let gridTop: CGFloat = 14
        let bottomPad: CGFloat = 14

        let innerW = tileW * CGFloat(cols) + colGap * CGFloat(cols - 1)
        let popW = padH * 2 + innerW
        let secRows = Int(ceil(Double(secondaryButtons.count) / Double(cols)))
        let bodyH = gridTop
            + featuredH + rowGap
            + tileH * CGFloat(secRows) + rowGap * CGFloat(max(0, secRows - 1))
            + bottomPad
        let popH = bodyH + 12

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y = min(bounds.height - popH - 16, round(anchorRect.maxY + 8))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        let featGap: CGFloat = 10
        let featW = floor((innerW - featGap) * 0.5)
        for (i, tile) in featuredButtons.enumerated() {
            tile.frame = CGRect(
                x: padH + CGFloat(i) * (featW + featGap),
                y: gridTop,
                width: featW,
                height: featuredH
            )
        }

        let secTop = gridTop + featuredH + rowGap
        for (index, tile) in secondaryButtons.enumerated() {
            let r = index / cols
            let c = index % cols
            tile.frame = CGRect(
                x: padH + CGFloat(c) * (tileW + colGap),
                y: secTop + CGFloat(r) * (tileH + rowGap),
                width: tileW,
                height: tileH
            )
        }
    }

    func presentAnimated() {
        setNeedsLayout()
        layoutIfNeeded()
        bubble.pinAnimationToPointer()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.86, y: 0.86)
        let allTiles = featuredButtons + secondaryButtons
        for tile in allTiles {
            tile.alpha = 0
            tile.transform = CGAffineTransform(translationX: 0, y: 5).scaledBy(x: 0.94, y: 0.94)
        }
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.84, initialSpringVelocity: 0.14,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
        for (i, tile) in allTiles.enumerated() {
            UIView.animate(withDuration: 0.24, delay: 0.025 + Double(i) * 0.014,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.08,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                tile.alpha = 1
                tile.transform = .identity
            }
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(translationX: 0, y: -4).scaledBy(x: 0.90, y: 0.90)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    @objc private func notebookTapped(_ sender: UIView) {
        HomePencilHaptics.tap(in: sender, strong: true)
        onSelectNotebook?()
    }

    @objc private func folderTapped(_ sender: UIView) {
        HomePencilHaptics.tap(in: sender, strong: true)
        onSelectFolder?()
    }

    @objc private func otherItemTapped(_ sender: UIView) {
        HomePencilHaptics.tap(in: sender)
        onDismiss?()
    }

    @objc private func dismissTapped() {
        onDismiss?()
    }
}

private final class HomeNewGridTileButton: UIControl {
    private let assetName: String
    private let featured: Bool
    private let iconView = UIImageView()
    private let label = UILabel()
    private var isHovered = false

    init(title: String, assetName: String, featured: Bool) {
        self.assetName = assetName
        self.featured = featured
        super.init(frame: .zero)
        layer.cornerRadius = featured ? 16 : 14
        layer.cornerCurve = .continuous

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(.alwaysOriginal)
        addSubview(iconView)

        label.text = title
        label.font = featured ? AppTheme.futuraDemi(13.5) : AppTheme.futuraMedium(12.2)
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        addSubview(label)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refresh(animated: false)
        }
        refresh(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:assetName:featured:)") }

    override var isHighlighted: Bool {
        didSet { refresh(animated: !isHighlighted) }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        refresh(animated: true)
    }

    private func refresh(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        label.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        let bg: UIColor
        if isHighlighted {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.18 : 0.12)
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.11 : 0.065)
        } else if featured {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.06 : 0.035)
        } else {
            bg = .clear
        }
        let sc: CGFloat = isHighlighted ? 0.93 : (isHovered ? 1.07 : 1.0)
        let apply = {
            self.backgroundColor = bg
            self.iconView.transform = CGAffineTransform(scaleX: sc, y: sc)
        }
        if animated {
            UIView.animate(withDuration: 0.13, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSide: CGFloat = featured ? 54 : 44
        let topOff: CGFloat = featured ? 13 : 10
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        iconView.center = CGPoint(x: bounds.midX, y: topOff + iconSide * 0.5)
        label.frame = CGRect(x: 4, y: topOff + iconSide + (featured ? 7 : 5),
                             width: max(12, bounds.width - 8), height: featured ? 20 : 18)
    }
}

// MARK: - V186 (#13): Empty Share-Sheet "Importieren" Modal (Closable ONLY via Liquid Glass ×)

/// Presented automatically when the user shares/opens an item into GoodNotes from the iOS Share Sheet.
/// Roughly sized like the Settings modal, dimmed backdrop, empty body, closable strictly via `×`.
final class ImportModalOverlayView: UIView {
    var onDismiss: (() -> Void)?

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.26
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        addSubview(panel)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.layer.borderColor = AppTheme.border.cgColor
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        titleLabel.text = "Importieren"
        titleLabel.font = AppTheme.futuraDemi(19.0)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        panelClip.addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        panelClip.addSubview(closeButton)

        headerDivider.backgroundColor = AppTheme.border
        headerDivider.isUserInteractionEnabled = false
        panelClip.addSubview(headerDivider)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.titleLabel.textColor = AppTheme.ink
            self.headerDivider.backgroundColor = AppTheme.border
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let side = max(280, round(min(min(bounds.width - 56, bounds.height - 72), 620)))
        panel.frame = CGRect(
            x: round((bounds.width - side) * 0.5),
            y: round((bounds.height - side) * 0.5),
            width: side,
            height: side
        )
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let headerH: CGFloat = 62
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: side - 14 - btnSide, y: round((headerH - btnSide) * 0.5),
                                   width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 60, y: 0, width: max(40, side - 120), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: side,
                                     height: 1.0 / max(1, traitCollection.displayScale))
    }

    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeTapped() {
        HomePencilHaptics.tap(in: closeButton)
        onDismiss?()
    }
}
