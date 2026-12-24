import UIKit
import ImageIO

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
/// V191: Plain white/dark rounded lower sheet over lightly green fog/waves header,
/// top-right larger Einstellungen button, responsive toolbar (Suchen UI-only, functional Auswählen,
/// Filter, Neu), multi-drag batch move, square tree "Bewegen" modal, and full Dark Mode.
final class HomeScreenView: UIView, UIScrollViewDelegate {
    var onOpenDocument: ((UUID, UIView?) -> Void)?
    var onExportDocument: ((HomeDocumentItem) -> Void)?
    var onTapSettings: (() -> Void)?
    weak var hostViewController: UIViewController?

    private enum HomeGridEntry {
        case folder(HomeFolderItem)
        case document(HomeDocumentItem)

        var id: UUID {
            switch self {
            case .folder(let f): return f.id
            case .document(let d): return d.id
            }
        }
        var name: String {
            switch self {
            case .folder(let f): return f.name
            case .document(let d): return d.name
            }
        }
        var isFavorite: Bool {
            switch self {
            case .folder(let f): return f.isFavorite
            case .document(let d): return d.isFavorite
            }
        }
        var createdAt: Date {
            switch self {
            case .folder(let f): return f.createdAt
            case .document(let d): return d.createdAt
            }
        }
        var updatedAt: Date {
            switch self {
            case .folder(let f): return f.updatedAt
            case .document(let d): return d.updatedAt
            }
        }
        var isFolder: Bool {
            if case .folder = self { return true }
            return false
        }
    }

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    /// V189 (#2): Aerial monochrome white-and-gray ocean waves header backdrop + seamless overscroll extension.
    private let headerExtensionView = HomeOceanWavesBackdropView()
    private let headerBandView = UIView()
    private let headerOceanView = HomeOceanWavesBackdropView()
    private let headerDivider = UIView()

    /// V191 (#7): Plain white (or dark surface in Dark Mode) lower sheet with rounded top corners.
    private let lowerSheetView = UIView()
    private let lowerSheetTopHairline = UIView()
    /// Legacy slime backdrop retained only hidden for binary compatibility.
    private let slimeBackdropView = HomeSlimeBackdropView()

    /// V189 (#2) / V191 (#12): True optical monochrome Liquid Glass "Hello" script title (2 lines when narrow).
    private let titleHost = HomeLiquidGlassTitleView()
    private let subtitleLabel = UILabel()

    /// V191 (#12): Larger standalone Liquid Glass `Einstellungen` button pinned to very top right.
    private let settingsPillContainer = UIView()
    private var settingsGlassView: UIVisualEffectView?
    private let settingsButton = HomeSquareIconButton(assetName: "G15SettingsGreen", tintWithInk: false, iconSide: 25)

    /// Normal toolbar host ("Dokumente" + horizontally scrollable responsive pills).
    private let normalToolbarHost = UIView()
    private let documentsHeadingLabel = UILabel()
    private let toolbarScrollView = UIScrollView()

    /// V191 (#12): Search pill (UI only — no search logic wired yet).
    private let searchPillContainer = UIView()
    private var searchGlassView: UIVisualEffectView?
    private let searchIconView = UIImageView()
    private let searchField = UITextField()
    private let searchCompactButton = HomeSquareIconButton(assetName: "B04LupeSearchGreen", tintWithInk: false, iconSide: 19)

    /// V191 (#12): Functional `Auswählen` pill.
    private let selectPillContainer = UIView()
    private var selectGlassView: UIVisualEffectView?
    private let selectButton = HomeLabeledIconButton(assetName: "B04SelectGreen", title: "Auswählen")

    private let filterPillContainer = UIView()
    private var filterGlassView: UIVisualEffectView?
    private let filterButton = HomeLabeledIconButton(assetName: "B03FilterGreen", title: HomeDocumentFilter.all.rawValue)

    private let newPillContainer = UIView()
    private var newGlassView: UIVisualEffectView?
    private let newButton = HomeLabeledIconButton(assetName: "B03PlusGreen", title: "Neu")

    /// V191 (#12): Crossfaded `Auswählen` mode toolbar spanning from `Dokumente` to the right edge.
    private let selectionToolbarHost = UIView()
    private let selectAllPillContainer = UIView()
    private var selectAllGlassView: UIVisualEffectView?
    // V203 (#5c): "Alle auswählen"/"Alle abwählen" with the CHECK icon of the Auswählen
    // button itself (custom asset — "kein Apple-Icon").
    private let selectAllButton = HomeLabeledIconButton(assetName: "B04SelectGreen", title: "Alle auswählen")
    private let selectionCountLabel = UILabel()
    private let selectionActionsScroll = UIScrollView()
    private let selCopyPillContainer = UIView()
    private var selCopyGlassView: UIVisualEffectView?
    private let selCopyButton = HomeLabeledIconButton(assetName: "B01Copy", title: "Kopieren")
    private let selMovePillContainer = UIView()
    private var selMoveGlassView: UIVisualEffectView?
    private let selMoveButton = HomeLabeledIconButton(assetName: "B04MoveBookGreen", title: "Bewegen")
    private let selDeletePillContainer = UIView()
    private var selDeleteGlassView: UIVisualEffectView?
    private let selDeleteButton = HomeLabeledIconButton(assetName: "B01Delete", title: "Papierkorb", isDestructive: true)
    private let selDonePillContainer = UIView()
    private var selDoneGlassView: UIVisualEffectView?
    private let selDoneButton = HomeSquareIconButton(assetName: "", tintWithInk: false, iconSide: 19, systemSymbol: "checkmark", symbolWeight: .bold, symbolColor: .white)

    /// V191 (#12): Selection state + batch copy clipboard.
    private var isSelectionMode = false
    private var selectedFolderIDs: Set<UUID> = []
    private var selectedDocumentIDs: Set<UUID> = []
    private var copiedBatchFolderIDs: [UUID] = []
    private var copiedBatchDocumentIDs: [UUID] = []
    private var isCompactToolbarIcons = false

    /// V189 (#18): Folder stage below the "Dokumente" toolbar with calm transitions & unclipped GlassBackButton.
    private let folderClipView = UIView()
    private let folderStageView = UIView()
    private let subfolderHeaderView = UIView()
    private let backButton = GlassBackButton(frame: .zero)
    private let breadcrumbScrollView = UIScrollView()
    private var breadcrumbViews: [UIView] = []
    private var isNavigatingFolder = false

    private let emptyStateLabel = UILabel()
    private var gridCells: [UIView] = []
    private var cellByID: [UUID: HomeFolderCellView] = [:]
    private var docCellByID: [UUID: HomeNotebookCellView] = [:]

    /// Subtle transient feedback toast (e.g. copy/paste confirmation).
    private let toastLabel = UILabel()
    private var toastWorkItem: DispatchWorkItem?

    private var currentFolderID: UUID? = nil
    private var selectedFilter: HomeDocumentFilter = .all
    private var selectedSort: HomeDocumentSort = HomeDocumentSort.persisted

    /// V189–V190 (#22/#13): Session-frozen ordering per folder level (`nil` key = root via sentinel UUID).
    /// Populated lazily from `selectedSort` ONLY when opening the Home Screen — edits never re-sort live!
    private static let rootOrderKey = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    private var displayedOrderByParent: [UUID: [UUID]] = [:]

    private weak var activeFilterPopover: HomeFilterPopoverOverlay?
    private weak var activeNewPopover: HomeNewItemPopoverOverlay?
    private weak var activeFolderMenu: HomeFolderActionMenuOverlay?
    private weak var activeFolderMenuAnchor: UIView?
    private weak var activeNotebookMenu: HomeNotebookActionMenuOverlay?
    private weak var activeNotebookMenuAnchor: UIView?
    private weak var activeFolderModal: HomeFolderEditorModalOverlay?
    private weak var activeNotebookModal: HomeCreateNotebookModalOverlay?
    private weak var activeMoveModal: HomeMoveModalOverlay?

    private var isSearchExpandedInCompact = false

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

        headerBandView.backgroundColor = .clear
        headerBandView.clipsToBounds = true
        contentView.addSubview(headerBandView)

        headerBandView.addSubview(headerOceanView)
        headerBandView.addSubview(titleHost)

        subtitleLabel.text = "Alles kostenlos. Erweiterte Funktionen."
        subtitleLabel.font = AppTheme.futuraMedium(14.5)
        subtitleLabel.textAlignment = .center
        subtitleLabel.isUserInteractionEnabled = false
        subtitleLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        subtitleLabel.layer.shadowRadius = 4
        headerBandView.addSubview(subtitleLabel)

        // V191 (#7): Replace legacy slime backdrop with a clean white/dark sheet with rounded top corners.
        slimeBackdropView.isHidden = true
        headerDivider.isHidden = true

        lowerSheetView.layer.cornerRadius = 28
        lowerSheetView.layer.cornerCurve = .continuous
        lowerSheetView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        lowerSheetView.layer.shadowColor = UIColor.black.cgColor
        lowerSheetView.layer.shadowRadius = 18
        lowerSheetView.layer.shadowOffset = CGSize(width: 0, height: -4)
        lowerSheetView.isUserInteractionEnabled = false
        contentView.addSubview(lowerSheetView)

        lowerSheetTopHairline.isUserInteractionEnabled = false
        lowerSheetTopHairline.layer.cornerRadius = 28
        lowerSheetTopHairline.layer.cornerCurve = .continuous
        lowerSheetTopHairline.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        lowerSheetTopHairline.layer.borderWidth = 0.75
        lowerSheetTopHairline.backgroundColor = .clear
        // V198 (#5c): the gray separator line under „Dokumente" is gone.
        lowerSheetTopHairline.isHidden = true
        lowerSheetView.addSubview(lowerSheetTopHairline)

        // V191 (#12): Larger standalone Liquid Glass `Einstellungen` button at very top right.
        configureGlassPill(container: settingsPillContainer, storage: &settingsGlassView, cornerRadius: 25)
        settingsButton.layer.cornerRadius = 25
        settingsButton.accessibilityLabel = "Einstellungen"
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        settingsPillContainer.addSubview(settingsButton)
        settingsButton.pressScaleView = settingsPillContainer
        addSubview(settingsPillContainer)

        // Normal lower toolbar host ("Dokumente" + horizontally scrollable pills).
        normalToolbarHost.backgroundColor = .clear
        normalToolbarHost.clipsToBounds = false
        contentView.addSubview(normalToolbarHost)

        // V191 (#12): No tapping at the top to navigate back a folder — back button only!
        documentsHeadingLabel.text = "Dokumente"
        documentsHeadingLabel.font = AppTheme.futuraDemi(26.0)
        documentsHeadingLabel.isUserInteractionEnabled = false
        normalToolbarHost.addSubview(documentsHeadingLabel)

        toolbarScrollView.showsHorizontalScrollIndicator = false
        toolbarScrollView.showsVerticalScrollIndicator = false
        toolbarScrollView.clipsToBounds = false
        toolbarScrollView.backgroundColor = .clear
        // V206 (#5): UIScrollView verzögert Content-Touches per Default — deshalb kam der
        // Klick-Puls der Pill-Buttons NUR beim Gedrückt-Halten (der Einstellungen-Knopf
        // liegt nicht in dieser Scroll-View und wirkte „sofort"). Sofort-Registrierung:
        // V208 (#5): DIE Haupt-ScrollView des Home-Screens verzögerte per Default JEDE
        // Touch-Weitergabe (delaysContentTouches = true) — deshalb kam das Presse-Feedback
        // aller Buttons (Toolbar-Pills UND Dokument-Kacheln) erst beim Gedrückt-Halten,
        // während der Einstellungen-Knopf (AUSSERHALB dieser Scroll-View) sofort reagierte.
        // V206 fixte nur die kleine toolbarScrollView — die große oben war die Ursache.
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        breadcrumbScrollView.delaysContentTouches = false
        breadcrumbScrollView.canCancelContentTouches = true
        selectionActionsScroll.delaysContentTouches = false
        selectionActionsScroll.canCancelContentTouches = true
        toolbarScrollView.delaysContentTouches = false
        toolbarScrollView.canCancelContentTouches = true
        normalToolbarHost.addSubview(toolbarScrollView)

        // Search pill (UI only — no search logic per V191 #12).
        configureGlassPill(container: searchPillContainer, storage: &searchGlassView, cornerRadius: 21)
        searchIconView.contentMode = .scaleAspectFit
        searchIconView.isUserInteractionEnabled = false
        searchPillContainer.addSubview(searchIconView)
        searchField.font = AppTheme.futuraMedium(14.0)
        searchField.borderStyle = .none
        searchField.clearButtonMode = .whileEditing
        searchField.returnKeyType = .search
        searchField.autocorrectionType = .no
        searchField.accessibilityLabel = "Suchen"
        searchField.addTarget(self, action: #selector(searchFieldDidEnd), for: .editingDidEndOnExit)
        searchPillContainer.addSubview(searchField)
        searchCompactButton.accessibilityLabel = "Suchen"
        searchCompactButton.isHidden = true
        searchCompactButton.addTarget(self, action: #selector(searchCompactTapped), for: .touchUpInside)
        searchPillContainer.addSubview(searchCompactButton)
        searchCompactButton.pressScaleView = searchPillContainer
        toolbarScrollView.addSubview(searchPillContainer)

        // Functional `Auswählen` pill.
        configureGlassPill(container: selectPillContainer, storage: &selectGlassView, cornerRadius: 21)
        selectButton.accessibilityLabel = "Auswählen"
        selectButton.addTarget(self, action: #selector(enterSelectionModeTapped), for: .touchUpInside)
        selectPillContainer.addSubview(selectButton)
        selectButton.pressScaleView = selectPillContainer
        toolbarScrollView.addSubview(selectPillContainer)

        configureGlassPill(container: filterPillContainer, storage: &filterGlassView, cornerRadius: 21)
        filterButton.accessibilityLabel = "Filter: \(selectedFilter.rawValue)"
        filterButton.addTarget(self, action: #selector(filterTapped), for: .touchUpInside)
        filterPillContainer.addSubview(filterButton)
        filterButton.pressScaleView = filterPillContainer
        toolbarScrollView.addSubview(filterPillContainer)

        configureGlassPill(container: newPillContainer, storage: &newGlassView, cornerRadius: 21)
        newButton.accessibilityLabel = "Neu"
        newButton.addTarget(self, action: #selector(newTapped), for: .touchUpInside)
        newPillContainer.addSubview(newButton)
        newButton.pressScaleView = newPillContainer
        toolbarScrollView.addSubview(newPillContainer)

        // V191 (#12): Selection mode toolbar (crossfades cleanly over normalToolbarHost).
        selectionToolbarHost.backgroundColor = .clear
        selectionToolbarHost.clipsToBounds = false
        selectionToolbarHost.alpha = 0
        selectionToolbarHost.isHidden = true
        contentView.addSubview(selectionToolbarHost)

        configureGlassPill(container: selectAllPillContainer, storage: &selectAllGlassView, cornerRadius: 21)
        selectAllButton.accessibilityLabel = "Alle auswählen"
        selectAllButton.addTarget(self, action: #selector(toggleSelectAllTapped), for: .touchUpInside)
        selectAllPillContainer.addSubview(selectAllButton)
        selectAllButton.pressScaleView = selectAllPillContainer
        selectionToolbarHost.addSubview(selectAllPillContainer)

        selectionCountLabel.font = AppTheme.futuraDemi(14.5)
        selectionCountLabel.textAlignment = .left
        selectionCountLabel.lineBreakMode = .byTruncatingTail
        selectionToolbarHost.addSubview(selectionCountLabel)

        selectionActionsScroll.showsHorizontalScrollIndicator = false
        selectionActionsScroll.showsVerticalScrollIndicator = false
        selectionActionsScroll.clipsToBounds = false
        selectionActionsScroll.backgroundColor = .clear
        selectionToolbarHost.addSubview(selectionActionsScroll)

        configureGlassPill(container: selCopyPillContainer, storage: &selCopyGlassView, cornerRadius: 21)
        selCopyButton.accessibilityLabel = "Auswahl kopieren"
        selCopyButton.addTarget(self, action: #selector(copySelectionTapped), for: .touchUpInside)
        selCopyPillContainer.addSubview(selCopyButton)
        selCopyButton.pressScaleView = selCopyPillContainer
        selectionActionsScroll.addSubview(selCopyPillContainer)

        configureGlassPill(container: selMovePillContainer, storage: &selMoveGlassView, cornerRadius: 21)
        selMoveButton.accessibilityLabel = "Auswahl bewegen"
        selMoveButton.addTarget(self, action: #selector(moveSelectionTapped), for: .touchUpInside)
        selMovePillContainer.addSubview(selMoveButton)
        selMoveButton.pressScaleView = selMovePillContainer
        selectionActionsScroll.addSubview(selMovePillContainer)

        configureGlassPill(container: selDeletePillContainer, storage: &selDeleteGlassView, cornerRadius: 21)
        selDeleteButton.accessibilityLabel = "In den Papierkorb"
        selDeleteButton.addTarget(self, action: #selector(deleteSelectionTapped), for: .touchUpInside)
        selDeletePillContainer.addSubview(selDeleteButton)
        selDeleteButton.pressScaleView = selDeletePillContainer
        selectionActionsScroll.addSubview(selDeletePillContainer)

        configureGlassPill(container: selDonePillContainer, storage: &selDoneGlassView, cornerRadius: 21)
        selDoneButton.backgroundColor = AppTheme.penSelection
        selDoneButton.accessibilityLabel = "Auswahl beenden"
        selDoneButton.addTarget(self, action: #selector(exitSelectionModeTapped), for: .touchUpInside)
        selDonePillContainer.addSubview(selDoneButton)
        selDoneButton.pressScaleView = selDonePillContainer
        selectionToolbarHost.addSubview(selDonePillContainer)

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

        // V189 (#18) / V191 (#12): Liquid Glass back button — ONLY way to go up; NO drag-out drop!
        backButton.setSymbol(name: "chevron.left", pointSize: 14.0, weight: .semibold)
        backButton.accessibilityLabel = "Zurück"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryDidChange(_:)),
            name: DocumentLibraryStore.libraryDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleThumbnailDidUpdate(_:)),
            name: DocumentLibraryStore.thumbnailDidUpdateNotification,
            object: nil
        )
        refreshTheme()
        applySortOnHomeOpen()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleLibraryDidChange(_ note: Notification) {
        if Thread.isMainThread {
            syncFolderCells(animated: true)
        } else {
            DispatchQueue.main.async { [weak self] in self?.syncFolderCells(animated: true) }
        }
    }

    @objc private func handleThumbnailDidUpdate(_ note: Notification) {
        guard let docID = note.userInfo?[DocumentLibraryStore.documentIDKey] as? UUID else { return }
        let refresh = { [weak self] in
            guard let self,
                  let cell = self.docCellByID[docID],
                  let fresh = DocumentLibraryStore.shared.document(withID: docID) else { return }
            cell.configure(with: fresh)
            cell.requestThumbnailIfNeeded(force: true)
        }
        if Thread.isMainThread { refresh() } else { DispatchQueue.main.async(execute: refresh) }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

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

    private func configureGlassPill(container: UIView, storage: inout UIVisualEffectView?, cornerRadius: CGFloat = 21) {
        container.backgroundColor = .clear
        container.layer.cornerRadius = cornerRadius
        container.layer.cornerCurve = .continuous
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.11
        container.layer.shadowRadius = 10
        container.layer.shadowOffset = CGSize(width: 0, height: 3)

        let glassView = UIVisualEffectView(effect: makeAdaptiveGlassEffect())
        glassView.layer.cornerRadius = cornerRadius
        glassView.layer.cornerCurve = .continuous
        glassView.clipsToBounds = true
        glassView.isUserInteractionEnabled = false
        glassView.layer.borderWidth = 0.65
        container.addSubview(glassView)
        storage = glassView
    }

    private func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        // V191 (#7 & #21): Full Home Screen Dark Mode + crisp plain white / dark rounded lower sheet.
        backgroundColor = dark
            ? UIColor(red: 0.086, green: 0.090, blue: 0.098, alpha: 1.0)
            : UIColor.white

        lowerSheetView.backgroundColor = dark
            ? UIColor(red: 0.095, green: 0.099, blue: 0.108, alpha: 1.0)
            : UIColor.white
        lowerSheetView.layer.shadowOpacity = dark ? 0.36 : 0.09
        lowerSheetTopHairline.layer.borderColor = (dark ? UIColor.white : UIColor.black)
            .withAlphaComponent(dark ? 0.12 : 0.055).cgColor

        headerExtensionView.updateTheme(isDark: dark)
        headerOceanView.updateTheme(isDark: dark)
        titleHost.updateTheme(isDark: dark)

        subtitleLabel.textColor = dark
            ? UIColor(white: 0.90, alpha: 0.92)
            : UIColor(red: 0.11, green: 0.18, blue: 0.14, alpha: 0.84)
        subtitleLabel.layer.shadowColor = (dark ? UIColor.black : UIColor.white).cgColor
        subtitleLabel.layer.shadowOpacity = dark ? 0.65 : 0.85

        documentsHeadingLabel.textColor = dark
            ? UIColor(white: 0.97, alpha: 1.0)
            : UIColor(white: 0.10, alpha: 1.0)
        selectionCountLabel.textColor = dark
            ? UIColor(white: 0.78, alpha: 1.0)
            : UIColor(white: 0.36, alpha: 1.0)

        // V209 (#7): „IMMER NOCH ein Apple Icon!!! IMMER NOCH NICHT!" — das schwarze
        // Ring-Icon wirkte generisch/Apple-artig und war der EINZIGE nicht-grüne Pill-Icon.
        // Jetzt IMMER die grüne Blattwerk-Lupe `B04LupeSearchGreen` (identisch mit dem
        // Compact-Suchbutton) mit Fallback-Kette — wie ALLE anderen Pill-Icons (grün),
        // volle Deckkraft statt 56 %-Auswaschung.
        searchIconView.image = (UIImage(named: "B04LupeSearchGreen", in: .module, compatibleWith: nil)
            ?? UIImage(named: "B04LupeSearchBlack", in: .module, compatibleWith: nil)
            ?? UIImage(named: "B04LupeSearchWhite", in: .module, compatibleWith: nil))?
            .withRenderingMode(.alwaysOriginal)
        searchIconView.alpha = 1.0
        searchField.textColor = dark ? UIColor(white: 0.96, alpha: 1.0) : UIColor(white: 0.11, alpha: 1.0)
        searchField.tintColor = AppTheme.penSelection
        searchField.attributedPlaceholder = NSAttributedString(
            string: "Suchen",
            attributes: [
                .foregroundColor: (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.44 : 0.38),
                .font: AppTheme.futuraMedium(14.0),
            ]
        )

        let style: UIUserInterfaceStyle = dark ? .dark : .light
        let pillBg = dark
            ? UIColor(red: 0.155, green: 0.162, blue: 0.174, alpha: 0.84)
            : UIColor(red: 0.955, green: 0.962, blue: 0.960, alpha: 0.88)
        // V202 (#3c): the option pills' backgrounds must be RECOGNIZABLE again
        // ("die Hintergründe der verschiedenen Optionen sind nicht mehr zu erkennen") —
        // the V201 glass tint was nearly invisible over the white sheet.
        let pillBorder = (dark ? UIColor.white : UIColor.black)
            .withAlphaComponent(dark ? 0.34 : 0.24).cgColor
        let allGlass: [UIVisualEffectView] = [
            settingsGlassView, searchGlassView, selectGlassView, filterGlassView, newGlassView,
            selectAllGlassView, selCopyGlassView, selMoveGlassView, selDeleteGlassView, selDoneGlassView,
        ].compactMap { $0 }
        for gv in allGlass {
            gv.overrideUserInterfaceStyle = style
            gv.effect = makeAdaptiveGlassEffect()
            if #available(iOS 26.0, *) {
                // V203 (#3c): STILL not recognizable after V202's boost ("Hintergründe der
                // Auswahl-Optionen nicht erkennbar") — near-solid pill surfaces now, so every
                // option reads as its own rounded button against the sheet.
                gv.backgroundColor = dark
                    ? UIColor(white: 0.13, alpha: 0.95)
                    : UIColor(white: 0.985, alpha: 0.97)
            } else {
                gv.backgroundColor = pillBg
            }
            gv.layer.borderColor = pillBorder
        }
        let allContainers = [
            settingsPillContainer, searchPillContainer, selectPillContainer, filterPillContainer, newPillContainer,
            selectAllPillContainer, selCopyPillContainer, selMovePillContainer, selDeletePillContainer, selDonePillContainer,
        ]
        for c in allContainers {
            c.layer.shadowOpacity = dark ? 0.34 : 0.10
        }
        selDoneButton.backgroundColor = AppTheme.penSelection

        emptyStateLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.48)
            : UIColor.black.withAlphaComponent(0.45)

        toastLabel.backgroundColor = dark
            ? UIColor(white: 0.22, alpha: 0.95)
            : UIColor(white: 0.14, alpha: 0.90)
        toastLabel.textColor = .white

        rebuildBreadcrumbs()
        for cell in cellByID.values { cell.refreshTheme() }
        for cell in docCellByID.values { cell.refreshTheme() }
        searchCompactButton.refreshTheme()
        selectButton.refreshTheme()
        filterButton.refreshTheme()
        newButton.refreshTheme()
        settingsButton.refreshTheme()
        selectAllButton.refreshTheme()
        selCopyButton.refreshTheme()
        selMoveButton.refreshTheme()
        selDeleteButton.refreshTheme()
        selDoneButton.refreshTheme()
        updateSelectionToolbarState()
    }

    // MARK: - V189 (#22): Open-Only Sorting Snapshot + Functional Filter

    private func orderKey(for parentID: UUID?) -> UUID {
        parentID ?? Self.rootOrderKey
    }

    /// Ensures `displayedOrderByParent[key]` exists (seeded once from `selectedSort`)
    /// and reconciles added/deleted IDs WITHOUT re-sorting existing items live!
    /// V190 (#13): Combines BOTH folders AND notebooks in one unified grid snapshot.
    private func sortEntries(_ entries: [HomeGridEntry], by sort: HomeDocumentSort) -> [HomeGridEntry] {
        switch sort {
        case .lastModified:
            return entries.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .oldest:
            return entries.sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .alphabet:
            return entries.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.createdAt < $1.createdAt
            }
        case .kind:
            // V190 (#9/#13): Folders first (alphabetical), then notebooks (alphabetical).
            return entries.sorted {
                if $0.isFolder != $1.isFolder { return $0.isFolder }
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.updatedAt > $1.updatedAt
            }
        }
    }

    private func orderedEntries(in parentID: UUID?, appendNewIDs: [UUID] = []) -> [HomeGridEntry] {
        let foldersInParent = HomeFolderStore.shared.allFolders
            .filter { $0.parentID == parentID }
            .map { HomeGridEntry.folder($0) }
        let docsInParent = DocumentLibraryStore.shared.activeDocuments(in: parentID)
            .map { HomeGridEntry.document($0) }
        let allInParent = foldersInParent + docsInParent
        let byID = Dictionary(uniqueKeysWithValues: allInParent.map { ($0.id, $0) })
        let key = orderKey(for: parentID)

        if displayedOrderByParent[key] == nil {
            let sorted = sortEntries(allInParent, by: selectedSort)
            displayedOrderByParent[key] = sorted.map(\.id)
        } else {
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
        case .all:
            return ordered
        case .folders:
            return ordered.filter(\.isFolder)
        case .documents:
            return ordered.filter { !$0.isFolder }
        case .favorites:
            return ordered.filter(\.isFavorite)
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
        // V210 (#3): „mach es bei Ordnern auch so … grau bleiben bis es geöffnet ist" —
        // der Snapshot der Bühne muss den grauen Press-State noch enthalten; erst DANACH
        // räumen die Popover-Cleanups (`clearPressedState`) auf.
        let pressSnapshot = folderStageView.snapshotView(afterScreenUpdates: false)
        pressSnapshot?.frame = folderStageView.frame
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

        if let pressSnapshot {
            folderClipView.addSubview(pressSnapshot)
        }

        currentFolderID = resolvedID
        // V229 (#7): Scroll-Position vor dem Umbau merken UND die alte
        // Inhaltshöhe. Schrumpft der Inhalt (Ordner mit weniger Inhalt),
        // würde die ScrollView den Offset beim Umbau HART auf das neue
        // Maximum klemmen (sichtbarer Sprung). Statt den gekappten Wert
        // zurückzusetzen (V228 — sprang trotzdem), bekommt die ScrollView
        // einen temporären unteren Inset in Höhe des Höhenverlusts: Der
        // alte Offset bleibt gültig, NICHTS springt, und der Inhalt rutscht
        // danach weich (eigene Animation) an den Anfang. Am Ende wird der
        // Inset bei Offset 0 folgenlos entfernt.
        let startOffsetY = scrollView.contentOffset.y
        let oldContentHeight = scrollView.contentSize.height
        syncFolderCells(animated: false, forceRecreate: true)
        setNeedsLayout()
        layoutIfNeeded()
        let deficit = max(0, oldContentHeight - scrollView.contentSize.height)
        scrollView.contentInset.bottom = deficit
        // Offset bleibt unverändert gültig (Inset hält ihn) — kein Setzen,
        // kein Sprung. Nur falls er trotzdem geklemmt wurde, zurückstellen.
        if abs(scrollView.contentOffset.y - startOffsetY) > 0.5 {
            scrollView.contentOffset = CGPoint(x: 0, y: startOffsetY)
        }

        // V190 (#9): Full-width horizontal slide all the way across when opening/closing folders.
        let shift: CGFloat = stageW * (direction == .push ? 1.0 : -1.0)
        folderStageView.layer.removeAllAnimations()
        folderStageView.transform = CGAffineTransform(translationX: shift, y: 0)
        folderStageView.alpha = 1.0

        UIView.animate(withDuration: 0.38, delay: 0,
                       usingSpringWithDamping: 0.96, initialSpringVelocity: 0.04,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.folderStageView.transform = .identity
            pressSnapshot?.transform = CGAffineTransform(translationX: -shift, y: 0)
        } completion: { _ in
            pressSnapshot?.removeFromSuperview()
            self.folderStageView.transform = .identity
            self.folderStageView.alpha = 1.0
            self.isNavigatingFolder = false
            self.backButton.isUserInteractionEnabled = true
        }
        // V229 (#7): SEPARAT weich an den Anfang rutschen (eigene Kurve,
        // etwas ruhiger als der Horizontalslide) — der Inhalt gleitet
        // hoch statt zu springen. Danach den temporären Inset entfernen.
        if startOffsetY > 0.5 || deficit > 0 {
            UIView.animate(withDuration: 0.45, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.scrollView.contentOffset = .zero
            } completion: { _ in
                UIView.performWithoutAnimation {
                    self.scrollView.contentInset.bottom = 0
                }
            }
        } else {
            scrollView.contentInset.bottom = 0
        }
    }

    /// V189–V190 (#9/#13/#18): Smoothly updates & repositions folder + notebook cells with unhurried spring motion.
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
            for cell in gridCells { cell.removeFromSuperview() }
            gridCells.removeAll()
            cellByID.removeAll()
            docCellByID.removeAll()
        }

        let items = orderedEntries(in: currentFolderID, appendNewIDs: newlyAddedIDs)
        let nextIDs = Set(items.map(\.id))

        // Capture outgoing cells so they fade/scale out smoothly while neighbors slide closed.
        var outgoing: [UIView] = []
        for (id, cell) in cellByID where !nextIDs.contains(id) {
            outgoing.append(cell)
        }
        for (id, cell) in docCellByID where !nextIDs.contains(id) {
            outgoing.append(cell)
        }
        for cell in outgoing {
            if let fc = cell as? HomeFolderCellView {
                cellByID.removeValue(forKey: fc.folder.id)
            } else if let dc = cell as? HomeNotebookCellView {
                docCellByID.removeValue(forKey: dc.document.id)
            }
            cell.isUserInteractionEnabled = false
            if !animated { cell.removeFromSuperview() }
        }

        var newlyCreated: [UIView] = []
        var nextCells: [UIView] = []
        for entry in items {
            switch entry {
            case .folder(let folder):
                if let existing = cellByID[folder.id] {
                    existing.update(with: folder)
                    existing.isSelectionMode = isSelectionMode
                    existing.isMultiSelected = selectedFolderIDs.contains(folder.id)
                    nextCells.append(existing)
                } else {
                    let cell = makeFolderCell(for: folder)
                    cell.isSelectionMode = isSelectionMode
                    cell.isMultiSelected = selectedFolderIDs.contains(folder.id)
                    folderStageView.addSubview(cell)
                    cellByID[folder.id] = cell
                    nextCells.append(cell)
                    newlyCreated.append(cell)
                }
            case .document(let doc):
                if let existing = docCellByID[doc.id] {
                    existing.configure(with: doc)
                    existing.isSelectionMode = isSelectionMode
                    existing.isMultiSelected = selectedDocumentIDs.contains(doc.id)
                    nextCells.append(existing)
                } else {
                    let cell = makeNotebookCell(for: doc)
                    cell.isSelectionMode = isSelectionMode
                    cell.isMultiSelected = selectedDocumentIDs.contains(doc.id)
                    folderStageView.addSubview(cell)
                    docCellByID[doc.id] = cell
                    nextCells.append(cell)
                    newlyCreated.append(cell)
                }
            }
        }
        gridCells = nextCells

        emptyStateLabel.text = emptyMessageForCurrentState()
        let showEmpty = items.isEmpty

        if animated {
            let targetFrames = computeCellFrames(count: gridCells.count, stageWidth: max(1, folderClipView.bounds.width))
            UIView.performWithoutAnimation {
                for (i, cell) in gridCells.enumerated() where newlyCreated.contains(where: { $0 === cell }) {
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
            // V190 (#9): Deliberately slower, calmer layout animation when reordering/moving/trashing.
            UIView.animate(withDuration: 0.48, delay: 0,
                           usingSpringWithDamping: 0.90, initialSpringVelocity: 0.04,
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
            self.syncFolderCells(animated: self.selectedFilter == .favorites)
        }
        cell.canAcceptDrop = { draggedID, targetID in
            HomeFolderStore.shared.canMoveFolder(id: draggedID, into: targetID)
        }
        cell.onDropFolder = { [weak self] draggedID, targetID in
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
        cell.canAcceptDocumentDrop = { docID, targetID in
            DocumentLibraryStore.shared.document(withID: docID)?.parentID != targetID
        }
        cell.onDropDocument = { [weak self] docID, targetID in
            guard let self else { return }
            DocumentLibraryStore.shared.moveDocument(id: docID, toParent: targetID)
            let targetKey = self.orderKey(for: targetID)
            if var list = self.displayedOrderByParent[targetKey], !list.contains(docID) {
                list.append(docID)
                self.displayedOrderByParent[targetKey] = list
            }
            self.syncFolderCells(animated: true)
        }
        cell.onToggleSelect = { [weak self] folder in
            self?.toggleSelection(folderID: folder.id)
        }
        cell.makeMultiDragItems = { [weak self] _, _ in
            self?.buildBatchDragItems(leadingFolderID: item.id, leadingDocID: nil)
        }
        cell.onMultiDragSessionChanged = { [weak self] active in
            self?.setBatchDragDimming(active)
        }
        cell.canAcceptBatchDrop = { batch, targetID in
            if batch.folderIDs.contains(targetID) { return false }
            let foldersOK = batch.folderIDs.allSatisfy { HomeFolderStore.shared.canMoveFolder(id: $0, into: targetID) }
            guard foldersOK else { return false }
            let anyChange = batch.folderIDs.contains { HomeFolderStore.shared.folder(withID: $0)?.parentID != targetID }
                || batch.documentIDs.contains { DocumentLibraryStore.shared.document(withID: $0)?.parentID != targetID }
            return anyChange
        }
        cell.onDropBatch = { [weak self] batch, targetID in
            self?.performMove(folderIDs: batch.folderIDs, documentIDs: batch.documentIDs, into: targetID, exitSelection: true)
        }
        return cell
    }

    private func makeNotebookCell(for item: HomeDocumentItem) -> HomeNotebookCellView {
        let cell = HomeNotebookCellView(document: item)
        cell.onOpen = { [weak self] doc, sourcePreview in
            guard let self, !self.isSelectionMode else { return }
            self.dismissPopovers(animated: false)
            self.onOpenDocument?(doc.id, sourcePreview)
        }
        cell.onTapMenu = { [weak self] doc, anchorView in
            guard let self, !self.isSelectionMode else { return }
            self.presentNotebookActionMenu(for: doc, anchorView: anchorView)
        }
        cell.onToggleFavorite = { [weak self] doc in
            guard let self else { return }
            _ = DocumentLibraryStore.shared.toggleFavorite(id: doc.id)
            self.syncFolderCells(animated: self.selectedFilter == .favorites)
        }
        cell.onToggleSelect = { [weak self] doc in
            self?.toggleSelection(documentID: doc.id)
        }
        cell.makeMultiDragItems = { [weak self] _, _ in
            self?.buildBatchDragItems(leadingFolderID: nil, leadingDocID: item.id)
        }
        cell.onMultiDragSessionChanged = { [weak self] active in
            self?.setBatchDragDimming(active)
        }
        return cell
    }

    // MARK: - V189 (#18) / V191 (#12): Read-Only Breadcrumb Path (No top-tap back, no drag-out!)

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
            // V191 (#12): Display-only breadcrumbs — only the back button navigates up, no drag-out!
            crumb.isUserInteractionEnabled = false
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

    /// V190 (#13): Opens the full `"Notizbuch erstellen"` modal matching `MoreTemplatesOverlayView` chrome.
    private func presentCreateNotebookModal() {
        dismissPopovers(animated: false)
        activeNotebookModal?.removeFromSuperview()
        let modal = HomeCreateNotebookModalOverlay()
        modal.frame = bounds
        modal.hostViewController = hostViewController ?? findNearestViewController()
        modal.onDismiss = { [weak self, weak modal] in
            if self?.activeNotebookModal === modal { self?.activeNotebookModal = nil }
            modal?.dismissAnimated {}
        }
        modal.onCreateNotebook = { [weak self, weak modal] name, template, cover in
            guard let self else { return }
            if self.activeNotebookModal === modal { self.activeNotebookModal = nil }
            let targetParent = self.currentFolderID
            let created = DocumentLibraryStore.shared.createNotebook(
                name: name,
                template: template,
                coverImage: cover,
                parentID: targetParent
            )
            self.syncFolderCells(animated: false, newlyAddedIDs: [created.id])
            self.setNeedsLayout()
            self.layoutIfNeeded()
            let sourceCard = self.docCellByID[created.id]?.previewShadowHost
            modal?.dismissAnimated { [weak self] in
                self?.onOpenDocument?(created.id, sourceCard)
            }
        }
        addSubview(modal)
        activeNotebookModal = modal
        modal.presentAnimated()
    }

    /// V201 (#3a/#3e): every menu/overlay open or close (a) re-evaluates each star against
    /// the overlay's REAL dimmed backdrop ("Sterne passen sich nicht an, während das
    /// Hauptmenü geöffnet ist") and (b) drops stale grey click backgrounds the moment no
    /// menu is open any more ("Der Klick-Hintergrund geht weg, sobald das Menü geschlossen
    /// wird").
    /// V204 (#2b): Pill-Container IMMER über bounds/center platzieren. `frame =` ist bei
    /// nicht-identity `transform` (Press-Puls klein/groß) undefiniert und hat die
    /// Größenänderungs-Animation zerschossen („immer noch keine schöne Größenänderungs-
    /// Animation"). Kinder (Buttons/Glass) dürfen weiter `frame` nutzen — sie liegen im
    /// untransformierten Koordinatenraum des Containers.
    fileprivate func placePill(_ view: UIView, _ rect: CGRect) {
        view.bounds = CGRect(origin: .zero, size: rect.size)
        view.center = CGPoint(x: rect.midX, y: rect.midY)
    }

    private func homeOverlaysChanged() {
        let anyMenuOpen = activeNewPopover != nil || activeFolderMenu != nil ||
            activeNotebookMenu != nil || activeFilterPopover != nil ||
            activeFolderModal != nil || activeNotebookModal != nil || activeMoveModal != nil
        var dimAlpha: CGFloat = 0
        if let pop = activeNewPopover { dimAlpha = max(dimAlpha, pop.backdropDimAlpha) }
        let dimmed = dimAlpha > 0.01
        for cell in cellByID.values {
            cell.applyMenuOverlayDimming(dimmed, dimAlpha: dimAlpha)
            if !anyMenuOpen { cell.clearPressedState() }
        }
        for cell in docCellByID.values {
            cell.applyMenuOverlayDimming(dimmed, dimAlpha: dimAlpha)
            if !anyMenuOpen { cell.clearPressedState() }
        }
    }

    private func presentNotebookActionMenu(for doc: HomeDocumentItem, anchorView: UIView) {
        dismissPopovers(animated: false)
        let anchor = anchorView.convert(anchorView.bounds, to: self)
        let hasBatchClipboard = !copiedBatchFolderIDs.isEmpty || !copiedBatchDocumentIDs.isEmpty
        let canPaste = hasBatchClipboard ||
            ((DocumentLibraryStore.shared.copiedDocumentID != nil) &&
             (DocumentLibraryStore.shared.document(withID: DocumentLibraryStore.shared.copiedDocumentID!) != nil))
        let menu = HomeNotebookActionMenuOverlay(
            frame: bounds,
            document: doc,
            anchorRect: anchor,
            canPaste: canPaste
        )
        menu.onOpenInNewWindow = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeNotebookMenu === menu {
                self.activeNotebookMenu = nil
                self.activeNotebookMenuAnchor = nil
            }
            menu?.dismissAnimated {
                // V203 (#5d): real iPadOS multi-window.
                _ = OpenInNewWindow.request(documentID: doc.id)
            }
        }
        menu.onLiveRename = { [weak self] newName in
            guard let self else { return }
            DocumentLibraryStore.shared.renameDocument(id: doc.id, to: newName)
            if let fresh = DocumentLibraryStore.shared.document(withID: doc.id),
               let cell = self.docCellByID[doc.id] {
                cell.configure(with: fresh)
            }
        }
        menu.onExport = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeNotebookMenu === menu {
                self.activeNotebookMenu = nil
                self.activeNotebookMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                guard let latest = DocumentLibraryStore.shared.document(withID: doc.id) else { return }
                self?.onExportDocument?(latest)
            }
        }
        menu.onMove = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeNotebookMenu === menu {
                self.activeNotebookMenu = nil
                self.activeNotebookMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                self?.presentMoveModal(folderIDs: [], documentIDs: [doc.id])
            }
        }
        menu.onCopy = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeNotebookMenu === menu {
                self.activeNotebookMenu = nil
                self.activeNotebookMenuAnchor = nil
            }
            let latestName = DocumentLibraryStore.shared.document(withID: doc.id)?.name ?? doc.name
            self.copiedBatchFolderIDs.removeAll()
            self.copiedBatchDocumentIDs.removeAll()
            DocumentLibraryStore.shared.copiedDocumentID = doc.id
            menu?.dismissAnimated { [weak self] in
                self?.showToast("„\(latestName)“ kopiert")
            }
        }
        menu.onPaste = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeNotebookMenu === menu {
                self.activeNotebookMenu = nil
                self.activeNotebookMenuAnchor = nil
            }
            let copiedID = DocumentLibraryStore.shared.copiedDocumentID
            let targetParent = self.currentFolderID
            menu?.dismissAnimated { [weak self] in
                guard let self else { return }
                if !self.copiedBatchFolderIDs.isEmpty || !self.copiedBatchDocumentIDs.isEmpty {
                    self.pasteBatchClipboard(into: targetParent, insertAfterID: doc.id)
                    return
                }
                guard let copiedID else { return }
                DocumentLibraryStore.shared.duplicateDocument(id: copiedID, into: targetParent) { [weak self] pasted in
                    guard let self, let pasted else { return }
                    self.syncFolderCells(animated: true, insertAfterID: doc.id, newlyAddedIDs: [pasted.id])
                    self.showToast("„\(pasted.name)“ eingefügt")
                }
            }
        }
        menu.onDelete = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeNotebookMenu === menu {
                self.activeNotebookMenu = nil
                self.activeNotebookMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                self?.confirmDeleteDocument(id: doc.id)
            }
        }
        menu.onDismiss = { [weak self, weak menu] in
            if self?.activeNotebookMenu === menu {
                self?.activeNotebookMenu = nil
                self?.activeNotebookMenuAnchor = nil
            }
            menu?.dismissAnimated()
            self?.homeOverlaysChanged()
        }
        addSubview(menu)
        activeNotebookMenu = menu
        activeNotebookMenuAnchor = anchorView
        menu.presentAnimated()
        homeOverlaysChanged()
    }

    private func confirmDeleteDocument(id: UUID) {
        guard let item = DocumentLibraryStore.shared.document(withID: id) else { return }
        let alert = UIAlertController(
            title: "In den Papierkorb",
            message: "Möchtest du das Notizbuch „\(item.name)“ wirklich in den Papierkorb verschieben?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "In den Papierkorb", style: .destructive) { [weak self] _ in
            guard let self else { return }
            DocumentLibraryStore.shared.moveDocumentToTrash(id: id)
            self.syncFolderCells(animated: true)
        })
        (hostViewController ?? findNearestViewController())?.present(alert, animated: true)
    }

    private func presentFolderActionMenu(for folder: HomeFolderItem, anchorView: UIView) {
        dismissPopovers(animated: false)
        let anchor = anchorView.convert(anchorView.bounds, to: self)
        let docsInside = DocumentLibraryStore.shared.activeDocuments(in: folder.id)
        let hasChildren = HomeFolderStore.shared.childCount(of: folder.id) > 0 || !docsInside.isEmpty
        let hasCopiedDoc = DocumentLibraryStore.shared.copiedDocumentID
            .flatMap { DocumentLibraryStore.shared.document(withID: $0) } != nil
        let hasBatchClipboard = !copiedBatchFolderIDs.isEmpty || !copiedBatchDocumentIDs.isEmpty
        let canPaste = hasBatchClipboard || HomeFolderStore.shared.hasCopiedFolder || hasCopiedDoc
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
                let docIDsBefore = DocumentLibraryStore.shared.activeDocuments(in: folder.id).map(\.id)
                let movedFolderIDs = HomeFolderStore.shared.unpackFolderContents(id: folder.id)
                let allMoved = movedFolderIDs + docIDsBefore
                if !allMoved.isEmpty {
                    self.syncFolderCells(animated: true, insertAfterID: folder.id, newlyAddedIDs: allMoved)
                }
            }
        }
        menu.onMove = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated { [weak self] in
                self?.presentMoveModal(folderIDs: [folder.id], documentIDs: [])
            }
        }
        menu.onCopy = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            let latestName = HomeFolderStore.shared.folder(withID: folder.id)?.name ?? folder.name
            self.copiedBatchFolderIDs.removeAll()
            self.copiedBatchDocumentIDs.removeAll()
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
                if !self.copiedBatchFolderIDs.isEmpty || !self.copiedBatchDocumentIDs.isEmpty {
                    self.pasteBatchClipboard(into: folder.id, insertAfterID: nil, targetName: targetName)
                    return
                }
                if let copiedDocID = DocumentLibraryStore.shared.copiedDocumentID,
                   DocumentLibraryStore.shared.document(withID: copiedDocID) != nil,
                   !HomeFolderStore.shared.hasCopiedFolder {
                    DocumentLibraryStore.shared.duplicateDocument(id: copiedDocID, into: folder.id) { [weak self] pasted in
                        guard let self, let pasted else { return }
                        let targetKey = self.orderKey(for: folder.id)
                        if var list = self.displayedOrderByParent[targetKey], !list.contains(pasted.id) {
                            list.append(pasted.id)
                            self.displayedOrderByParent[targetKey] = list
                        }
                        self.showToast("In „\(targetName)“ eingefügt")
                    }
                } else if let pasted = HomeFolderStore.shared.pasteCopiedFolder(into: folder.id) {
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
            self?.homeOverlaysChanged()
        }
        addSubview(menu)
        activeFolderMenu = menu
        activeFolderMenuAnchor = anchorView
        menu.presentAnimated()
        homeOverlaysChanged()
    }

    private func confirmDeleteFolder(id: UUID) {
        guard let item = HomeFolderStore.shared.folder(withID: id) else { return }
        let descendants = HomeFolderStore.shared.totalDescendantCount(of: id)
        var subtree: Set<UUID> = [id]
        var growing = true
        while growing {
            growing = false
            for f in HomeFolderStore.shared.allFolders {
                if let p = f.parentID, subtree.contains(p), !subtree.contains(f.id) {
                    subtree.insert(f.id)
                    growing = true
                }
            }
        }
        let docCount = DocumentLibraryStore.shared.allActiveDocuments()
            .filter { $0.parentID.map { subtree.contains($0) } ?? false }.count
        let message: String
        if descendants == 0 && docCount == 0 {
            message = "Möchtest du den Ordner „\(item.name)“ wirklich löschen?"
        } else {
            var parts: [String] = []
            if descendants > 0 {
                parts.append(descendants == 1 ? "1 Unterordner" : "\(descendants) Unterordner")
            }
            if docCount > 0 {
                parts.append(docCount == 1 ? "1 Notizbuch" : "\(docCount) Notizbücher")
            }
            message = "„\(item.name)“ enthält \(parts.joined(separator: " und ")). Alles wird in den Papierkorb verschoben."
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
        // V190 (#9): Generous top padding inside `subfolderHeaderView` so `GlassBackButton` is NEVER clipped at the top!
        let gridTop: CGFloat = subfolderHeaderView.isHidden ? 16 : 78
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

        // V191 (#12): Wrap "GoodNotes" and "Advanced" onto two lines in narrow multitasking windows.
        let useTwoLines = w < 610
        titleHost.prefersTwoLines = useTwoLines

        // Generous upper lightly green waves/fog header band showcasing the Liquid Glass cursive title.
        let compact = h < 660
        let baseHeaderH: CGFloat
        if useTwoLines {
            baseHeaderH = max(compact ? 275 : 318, min(compact ? 335 : 390, h * 0.39))
        } else {
            baseHeaderH = max(compact ? 250 : 296, min(compact ? 310 : 366, h * 0.36))
        }
        let headerH = round(baseHeaderH) + topSafe
        let extH: CGFloat = 620
        headerExtensionView.frame = CGRect(x: 0, y: -extH, width: w, height: extH)
        headerExtensionView.waveOriginPt = CGPoint(x: 0, y: -extH)

        headerBandView.frame = CGRect(x: 0, y: 0, width: w, height: headerH + 34)
        headerOceanView.frame = headerBandView.bounds
        headerOceanView.waveOriginPt = .zero

        // Title spans cleanly across header width; align its wave refraction coordinates pixel-exact!
        let sidePad: CGFloat = w >= 900 ? 44 : (w >= 660 ? 30 : 18)
        let titleMaxW = min(w - 40, useTwoLines ? 520 : 860)
        let titleH: CGFloat = useTwoLines
            ? round(max(134, min(204, titleMaxW * 0.43)))
            : round(max(94, min(172, titleMaxW * 0.21)))
        let bodyCenterY = topSafe + (headerH - topSafe) * (useTwoLines ? 0.45 : 0.46)
        titleHost.frame = CGRect(
            x: round((w - titleMaxW) * 0.5),
            y: round(bodyCenterY - titleH * 0.5),
            width: titleMaxW,
            height: titleH
        )
        titleHost.waveOriginInHeader = titleHost.frame.origin
        subtitleLabel.frame = CGRect(x: 24, y: titleHost.frame.maxY + 4, width: w - 48, height: 22)

        // V191 (#12): Larger standalone `Einstellungen` button pinned to very top right of Home.
        let settingsSide: CGFloat = 50
        placePill(settingsPillContainer, CGRect(
            x: w - max(16, sidePad - 6) - settingsSide,
            y: topSafe + 12,
            width: settingsSide,
            height: settingsSide
        ))
        settingsGlassView?.frame = settingsPillContainer.bounds
        settingsButton.frame = settingsPillContainer.bounds

        // V191 (#7): Plain white/dark lower sheet with rounded top-left & top-right corners overlapping waves.
        let sheetOverlap: CGFloat = 24
        let sheetTop = headerH - sheetOverlap
        let toolbarY = sheetTop + 22
        let pillH: CGFloat = 42
        let pillGap: CGFloat = 9

        // V210 (#3): „wenn man fertig mit dem Auswählen ist sind Dokumente und alle Buttons
        // nach links gerutscht" — beim Exit liegt ein Scale-Transform (0.97) auf den Hosts;
        // ein `frame`-Set DURCH einen Transform verzerrt bounds/center = alles rutscht.
        // Transform-sicher: bounds + center (wie `placePill`/`setRestingFrame`).
        for host in [normalToolbarHost, selectionToolbarHost] {
            host.bounds = CGRect(origin: .zero, size: CGSize(width: w, height: pillH))
            host.center = CGPoint(x: w * 0.5, y: toolbarY + pillH * 0.5)
        }

        // Responsive normal toolbar: Dokumente + [Suchen | Auswählen | Filter | Neu]
        // 1) Full labels + wide search field
        // 2) Full labels + compact search field
        // 3) Round icon-only buttons (`42×42`)
        // 4) Horizontally scrollable strip if still too tight!
        // V206 (#5): EINHEITLICHE Positionen für ALLE — die Kopfzeile misst nicht mehr mit
        // (ihr Text wechselt je Modus/Ordner → alle Knöpfe rutschten nach links/rechts),
        // und die Pillen bekommen feste Breiten (der Filter-Titel variiert!).
        // V208 (#5): EINHEITLICHE FESTE PLÄTZE FÜR ALLE — „behalte alle Buttons da wo sie
        // sind, wie im Bild, oder einheitlich als feste Plätze für ALLE Buttons". Die
        // Buttons stehen IMMER direkt neben „Dokumente" (linker Anker, kein Right-Anchoring
        // mehr — das ließ alles „wackeln"), die Breiten sind KONSTANT über alle Zustände
        // (auch „Ausgewählt" im Auswahl-Modus!), und es gibt KEINEN Icon-only-Wechsel mehr,
        // der die Pillen „vergrößern/verkleinern nach rechts" ließ. Bei zu wenig Platz
        // scrollt die Leiste horizontal — Positionen bleiben identisch.
        let headingW: CGFloat = 150
        documentsHeadingLabel.frame = CGRect(x: sidePad, y: 0, width: headingW, height: pillH)

        let stripX = sidePad + headingW + 14
        let stripAvailW = max(44, w - sidePad - stripX)

        let fullSelectW = selectButton.fullPreferredWidth
        // Feste Filter-Breite = breitester Filtername über ALLE Zustände (auch „Ausgewählt").
        let filterMeasure = UILabel()
        filterMeasure.font = AppTheme.futuraDemi(14.0)
        let fullFilterW: CGFloat = {
            var maxW: CGFloat = 0
            for f in HomeDocumentFilter.allCases {
                filterMeasure.text = f.rawValue
                maxW = max(maxW, ceil(filterMeasure.sizeThatFits(CGSize(width: 220, height: 24)).width))
            }
            filterMeasure.text = "Ausgewählt"
            maxW = max(maxW, ceil(filterMeasure.sizeThatFits(CGSize(width: 220, height: 24)).width))
            return max(filterButton.fullPreferredWidth, 14 + 19 + 7 + maxW + 15)
        }()
        let fullNewW = newButton.fullPreferredWidth

        // Immer volle Breiten, immer dieselben Positionen.
        isCompactToolbarIcons = false
        selectButton.isIconOnly = false
        filterButton.isIconOnly = false
        newButton.isIconOnly = false

        let searchW: CGFloat = 226
        let selW = fullSelectW
        let filW = fullFilterW
        let newW = fullNewW

        searchIconView.isHidden = false
        searchField.isHidden = false
        searchCompactButton.isHidden = true

        let totalStripW = searchW + pillGap + selW + pillGap + filW + pillGap + newW
        toolbarScrollView.frame = CGRect(x: stripX, y: 0, width: stripAvailW, height: pillH)
        // V209 (#4): „mach sie wieder RECHTS … in der Nähe vom Plus" — rechter Anker
        // (V208 hatte fälschlich links verankert). Bei Platzmangel links + scrollen.
        let startOffsetX: CGFloat = max(0, stripAvailW - totalStripW)
        var cx = startOffsetX
        placePill(searchPillContainer, CGRect(x: cx, y: 0, width: searchW, height: pillH))
        searchGlassView?.frame = searchPillContainer.bounds
        searchIconView.frame = CGRect(x: 13, y: round((pillH - 17) * 0.5), width: 17, height: 17)
        searchField.frame = CGRect(x: 36, y: 0, width: max(20, searchW - 44), height: pillH)
        searchCompactButton.frame = searchPillContainer.bounds
        cx += searchW + pillGap

        placePill(selectPillContainer, CGRect(x: cx, y: 0, width: selW, height: pillH))
        selectGlassView?.frame = selectPillContainer.bounds
        selectButton.frame = selectPillContainer.bounds
        cx += selW + pillGap

        placePill(filterPillContainer, CGRect(x: cx, y: 0, width: filW, height: pillH))
        filterGlassView?.frame = filterPillContainer.bounds
        filterButton.frame = filterPillContainer.bounds
        cx += filW + pillGap

        placePill(newPillContainer, CGRect(x: cx, y: 0, width: newW, height: pillH))
        newGlassView?.frame = newPillContainer.bounds
        newButton.frame = newPillContainer.bounds

        toolbarScrollView.contentSize = CGSize(width: max(stripAvailW, totalStripW), height: pillH)
        toolbarScrollView.isScrollEnabled = totalStripW > stripAvailW + 1
        toolbarScrollView.alwaysBounceHorizontal = totalStripW > stripAvailW + 1
        toolbarScrollView.clipsToBounds = totalStripW > stripAvailW + 1

        // V202 (#3b): the selection toolbar lays itself out in its OWN method so selection
        // changes animate only the pills (never the whole Home screen).
        layoutSelectionToolbarContent()

        // Folder clip & stage below toolbar (extra top buffer keeps `GlassBackButton` & its shadow 100% unclipped!).
        let stageTop = toolbarY + pillH + 2
        let cellFrames = computeCellFrames(count: gridCells.count, stageWidth: w)
        let m = computeGridMetrics(for: w)

        let gridBottom = cellFrames.last?.maxY ?? (m.gridTop + 140)
        let minStageH = max(280, h - stageTop - botSafe)
        let stageH = max(minStageH, gridBottom + 60 + botSafe)

        folderClipView.frame = CGRect(x: 0, y: stageTop, width: w, height: stageH)
        if !isNavigatingFolder {
            folderStageView.frame = folderClipView.bounds
        }

        // V190 (#9): 62 pt height starting at y = 10 gives `GlassBackButton` (38×38) a full 22 pt unclipped top margin!
        let subHeaderH: CGFloat = 62
        subfolderHeaderView.frame = CGRect(x: sidePad, y: 10, width: max(120, w - sidePad * 2), height: subHeaderH)
        let backSide: CGFloat = 38
        backButton.frame = CGRect(x: 0, y: round((subHeaderH - backSide) * 0.5), width: backSide, height: backSide)
        backButton.isEnabled = !isSelectionMode
        backButton.alpha = isSelectionMode ? 0.36 : 1.0
        let crumbX = backButton.frame.maxX + 14
        breadcrumbScrollView.frame = CGRect(
            x: crumbX,
            y: round((subHeaderH - 40) * 0.5),
            width: max(40, subfolderHeaderView.bounds.width - crumbX),
            height: 40
        )
        layoutBreadcrumbs()

        for (i, cell) in gridCells.enumerated() where cellFrames.indices.contains(i) {
            cell.frame = cellFrames[i]
        }

        emptyStateLabel.frame = CGRect(x: 32, y: m.gridTop + 52, width: w - 64, height: 48)

        let totalContentH = max(h + 1, stageTop + stageH)
        contentView.frame = CGRect(x: 0, y: 0, width: w, height: totalContentH)
        scrollView.contentSize = CGSize(width: w, height: totalContentH)

        // Extend rounded lower sheet past bottom for smooth rubber-band overscroll!
        lowerSheetView.frame = CGRect(x: 0, y: sheetTop, width: w, height: totalContentH - sheetTop + 600)
        lowerSheetTopHairline.frame = CGRect(x: -1, y: 0, width: w + 2, height: 64)

        // Keep open overlays positioned cleanly across layout / rotation changes.
        if let f = activeFilterPopover {
            f.frame = bounds
            f.anchorRect = filterPillContainer.convert(filterPillContainer.bounds, to: self)
            f.setNeedsLayout()
        }
        if let n = activeNewPopover {
            n.frame = bounds
            n.anchorRect = newPillContainer.convert(newPillContainer.bounds, to: self)
            n.setNeedsLayout()
        }
        if let menu = activeFolderMenu, let anchor = activeFolderMenuAnchor, anchor.window != nil {
            menu.frame = bounds
            menu.anchorRect = anchor.convert(anchor.bounds, to: self)
            menu.setNeedsLayout()
        }
        if let menu = activeNotebookMenu, let anchor = activeNotebookMenuAnchor, anchor.window != nil {
            menu.frame = bounds
            menu.anchorRect = anchor.convert(anchor.bounds, to: self)
            menu.setNeedsLayout()
        }
        activeFolderModal?.frame = bounds
        activeNotebookModal?.frame = bounds
        activeMoveModal?.frame = bounds

        // Keep top-right settings button above scrollView but below modal/popover overlays.
        if let idx = subviews.firstIndex(of: scrollView), subviews.indices.contains(idx + 1) {
            insertSubview(settingsPillContainer, aboveSubview: scrollView)
        }

        // Toast badge bottom-center
        let toastFit = toastLabel.sizeThatFits(CGSize(width: w - 64, height: 34))
        let tw = min(w - 48, ceil(toastFit.width) + 28)
        let th: CGFloat = 32
        toastLabel.frame = CGRect(x: round((w - tw) * 0.5), y: h - botSafe - th - 26, width: tw, height: th)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // V209 (#4): „die Buttons springen … MIT dem Dokument Titel ein Stück nach links
        // oder rechts" — horizontaler Overscroll/Drift des Haupt-Scrolls verschiebt die
        // GESAMTE Inhaltszeile. Der Haupt-Scroll läuft NUR vertikal.
        if scrollView === self.scrollView, scrollView.contentOffset.x != 0 {
            scrollView.contentOffset.x = 0
        }
        if scrollView === toolbarScrollView, !toolbarScrollView.isScrollEnabled,
           toolbarScrollView.contentOffset.x != 0 {
            toolbarScrollView.contentOffset.x = 0
        }
        // Parallax fade slightly or keep pinned cleanly in top-right corner
        if let f = activeFilterPopover {
            f.anchorRect = filterPillContainer.convert(filterPillContainer.bounds, to: self)
            f.setNeedsLayout()
        }
        if let n = activeNewPopover {
            n.anchorRect = newPillContainer.convert(newPillContainer.bounds, to: self)
            n.setNeedsLayout()
        }
        if let menu = activeFolderMenu, let anchor = activeFolderMenuAnchor, anchor.window != nil {
            menu.anchorRect = anchor.convert(anchor.bounds, to: self)
            menu.setNeedsLayout()
        }
        if let menu = activeNotebookMenu, let anchor = activeNotebookMenuAnchor, anchor.window != nil {
            menu.anchorRect = anchor.convert(anchor.bounds, to: self)
            menu.setNeedsLayout()
        }
    }

    // MARK: - V191 (#12 & #14): Selection Mode (`Auswählen`), Multi-Drag Batch & Square Tree "Bewegen"

    /// V202 (#3b): selection toolbar layout as its own unit. Running the FULL-screen
    /// `layoutIfNeeded` on every selection change animated the whole Home ("Auswahlen
    /// flackert beim Öffnen") — only these pills ever move when the count text changes.
    private func layoutSelectionToolbarContent() {
        let w = selectionToolbarHost.bounds.width
        let pillH = selectionToolbarHost.bounds.height
        guard w > 1, pillH > 1 else { return }
        let pillGap: CGFloat = 9
        let sidePad: CGFloat = w >= 900 ? 44 : (w >= 660 ? 30 : 18)

        // V191 (#12): Selection mode toolbar layout (left select-all, center count + actions scroll, far right green ✓).
        let compactSel = w < 690
        selectAllButton.isIconOnly = w < 450
        // V207 (#5): feste Breite über BEIDE Titel-Varianten gemessen („Alle auswählen" /
        // „Alle abwählen") — sonst rutscht beim Umschalten alles nach rechts.
        let allW: CGFloat = {
            guard !selectAllButton.isIconOnly else { return pillH }
            let probe = UILabel()
            probe.font = AppTheme.futuraDemi(14.0)
            var maxW: CGFloat = 0
            for t in ["Alle auswählen", "Alle abwählen"] {
                probe.text = t
                maxW = max(maxW, ceil(probe.sizeThatFits(CGSize(width: 220, height: 24)).width))
            }
            return max(selectAllButton.fullPreferredWidth, 14 + 19 + 7 + maxW + 15)
        }()
        placePill(selectAllPillContainer, CGRect(x: sidePad, y: 0, width: allW, height: pillH))
        selectAllGlassView?.frame = selectAllPillContainer.bounds
        selectAllButton.frame = selectAllPillContainer.bounds

        placePill(selDonePillContainer, CGRect(x: w - sidePad - pillH, y: 0, width: pillH, height: pillH))
        selDoneGlassView?.frame = selDonePillContainer.bounds
        selDoneButton.frame = selDonePillContainer.bounds

        let showCountText = w >= 540
        selectionCountLabel.isHidden = !showCountText
        let countX = selectAllPillContainer.frame.maxX + 12
        // V207 (#5): EXAKT feste Zähler-Breite — Titelwechsel („1 ausgewählt" → „23
        // ausgewählt") darf die Aktions-Buttons nicht verschieben.
        let countFitW: CGFloat = showCountText ? 128 : 0
        selectionCountLabel.frame = CGRect(x: countX, y: 0, width: countFitW, height: pillH)

        selCopyButton.isIconOnly = compactSel
        selMoveButton.isIconOnly = compactSel
        selDeleteButton.isIconOnly = compactSel
        let sCopyW: CGFloat = compactSel ? pillH : selCopyButton.fullPreferredWidth
        let sMoveW: CGFloat = compactSel ? pillH : selMoveButton.fullPreferredWidth
        let sDelW: CGFloat = compactSel ? pillH : selDeleteButton.fullPreferredWidth
        let selActTotalW = sCopyW + pillGap + sMoveW + pillGap + sDelW

        let selActX = (showCountText ? selectionCountLabel.frame.maxX : selectAllPillContainer.frame.maxX) + 10
        let selActAvailW = max(44, selDonePillContainer.frame.minX - 10 - selActX)
        selectionActionsScroll.frame = CGRect(x: selActX, y: 0, width: selActAvailW, height: pillH)
        var sx = max(0, selActAvailW - selActTotalW)
        placePill(selCopyPillContainer, CGRect(x: sx, y: 0, width: sCopyW, height: pillH))
        selCopyGlassView?.frame = selCopyPillContainer.bounds
        selCopyButton.frame = selCopyPillContainer.bounds
        sx += sCopyW + pillGap
        placePill(selMovePillContainer, CGRect(x: sx, y: 0, width: sMoveW, height: pillH))
        selMoveGlassView?.frame = selMovePillContainer.bounds
        selMoveButton.frame = selMovePillContainer.bounds
        sx += sMoveW + pillGap
        placePill(selDeletePillContainer, CGRect(x: sx, y: 0, width: sDelW, height: pillH))
        selDeleteGlassView?.frame = selDeletePillContainer.bounds
        selDeleteButton.frame = selDeletePillContainer.bounds
        selectionActionsScroll.contentSize = CGSize(width: max(selActAvailW, selActTotalW), height: pillH)
        selectionActionsScroll.isScrollEnabled = selActTotalW > selActAvailW + 1
        selectionActionsScroll.alwaysBounceHorizontal = selActTotalW > selActAvailW + 1
        selectionActionsScroll.clipsToBounds = selActTotalW > selActAvailW + 1
    }

    private func setSelectionMode(_ enabled: Bool, animated: Bool) {
        guard isSelectionMode != enabled else { return }
        dismissPopovers(animated: false)
        endEditing(true)
        isSelectionMode = enabled
        selectedFolderIDs.removeAll()
        selectedDocumentIDs.removeAll()

        for cell in cellByID.values {
            cell.isSelectionMode = enabled
            cell.isMultiSelected = false
        }
        for cell in docCellByID.values {
            cell.isSelectionMode = enabled
            cell.isMultiSelected = false
        }
        // V202 (#3b): lay the toolbar out NOW (not animated) — the old code ran a spring
        // relayout and then the crossfade (two competing animations = the entry flicker).
        updateSelectionToolbarState(animated: false)
        setNeedsLayout()

        // V210 (#3): Layout JETZT (untransformiert) — kein Layout-Durchlauf mehr
        // mitten in den Transform-Animationen.
        setNeedsLayout()
        layoutIfNeeded()
        if enabled {
            selectionToolbarHost.isHidden = false
            selectionToolbarHost.alpha = 0
            selectionToolbarHost.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
        } else {
            normalToolbarHost.isHidden = false
            normalToolbarHost.alpha = 0
            normalToolbarHost.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
        }

        let apply = {
            self.normalToolbarHost.alpha = enabled ? 0 : 1
            self.normalToolbarHost.transform = enabled ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            self.selectionToolbarHost.alpha = enabled ? 1 : 0
            self.selectionToolbarHost.transform = enabled ? .identity : CGAffineTransform(scaleX: 0.97, y: 0.97)
            self.backButton.alpha = enabled ? 0.36 : 1.0
        }
        let finish: (Bool) -> Void = { _ in
            self.normalToolbarHost.isHidden = enabled
            self.selectionToolbarHost.isHidden = !enabled
            self.backButton.isEnabled = !enabled
        }
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.12,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply, completion: finish)
        } else {
            apply()
            finish(true)
        }
    }

    private func toggleSelection(folderID: UUID) {
        if selectedFolderIDs.contains(folderID) {
            selectedFolderIDs.remove(folderID)
            cellByID[folderID]?.isMultiSelected = false
        } else {
            selectedFolderIDs.insert(folderID)
            cellByID[folderID]?.isMultiSelected = true
        }
        updateSelectionToolbarState()
    }

    private func toggleSelection(documentID: UUID) {
        if selectedDocumentIDs.contains(documentID) {
            selectedDocumentIDs.remove(documentID)
            docCellByID[documentID]?.isMultiSelected = false
        } else {
            selectedDocumentIDs.insert(documentID)
            docCellByID[documentID]?.isMultiSelected = true
        }
        updateSelectionToolbarState()
    }

    private func updateSelectionToolbarState(animated: Bool = true) {
        let visibleFolderIDs = Set(cellByID.keys)
        let visibleDocIDs = Set(docCellByID.keys)
        selectedFolderIDs.formIntersection(visibleFolderIDs)
        selectedDocumentIDs.formIntersection(visibleDocIDs)

        let totalVisible = visibleFolderIDs.count + visibleDocIDs.count
        let totalSelected = selectedFolderIDs.count + selectedDocumentIDs.count
        let allSelected = totalVisible > 0 && totalSelected == totalVisible

        selectAllButton.setTitle(allSelected ? "Alle abwählen" : "Alle auswählen")
        selectAllButton.isEnabled = totalVisible > 0
        selectAllPillContainer.alpha = totalVisible > 0 ? 1.0 : 0.42

        if totalSelected == 0 {
            selectionCountLabel.text = "Auswählen"
        } else if totalSelected == 1 {
            selectionCountLabel.text = "1 ausgewählt"
        } else {
            selectionCountLabel.text = "\(totalSelected) ausgewählt"
        }

        let hasAny = totalSelected > 0
        for (btn, container) in [
            (selCopyButton, selCopyPillContainer),
            (selMoveButton, selMovePillContainer),
            (selDeleteButton, selDeletePillContainer),
        ] {
            btn.isEnabled = hasAny
            container.alpha = hasAny ? 1.0 : 0.40
        }
        // V202 (#3b): animate ONLY the selection pills' own layout — the old full-screen
        // `layoutIfNeeded` made the entire Home shimmer on every selection change
        // ("Auswahlen flackert").
        if animated {
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0.12,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutSelectionToolbarContent()
            }
        } else {
            layoutSelectionToolbarContent()
        }
    }

    /// V191 (#12): Gathers ALL selected folders & documents at the touch point as a multi-item drag stack!
    private func buildBatchDragItems(leadingFolderID: UUID?, leadingDocID: UUID?) -> [UIDragItem] {
        let batch = HomeDraggedBatch(folderIDs: selectedFolderIDs, documentIDs: selectedDocumentIDs)
        var orderedViews: [UIView] = []
        if let fid = leadingFolderID, let v = cellByID[fid] { orderedViews.append(v) }
        if let did = leadingDocID, let v = docCellByID[did] { orderedViews.append(v) }
        for cell in gridCells {
            if let fc = cell as? HomeFolderCellView, selectedFolderIDs.contains(fc.folder.id),
               !orderedViews.contains(where: { $0 === fc }) {
                orderedViews.append(fc)
            } else if let dc = cell as? HomeNotebookCellView, selectedDocumentIDs.contains(dc.document.id),
                      !orderedViews.contains(where: { $0 === dc }) {
                orderedViews.append(dc)
            }
        }
        guard !orderedViews.isEmpty else { return [] }
        var items: [UIDragItem] = []
        for (idx, v) in orderedViews.enumerated() {
            let provider = NSItemProvider()
            let typeID = (v is HomeFolderCellView)
                ? HomeFolderCellView.dragTypeIdentifier
                : HomeNotebookCellView.dragTypeIdentifier
            let data = Data("batch-\(idx)".utf8)
            provider.registerDataRepresentation(forTypeIdentifier: typeID, visibility: .ownProcess) { completion in
                completion(data, nil)
                return nil
            }
            let dragItem = UIDragItem(itemProvider: provider)
            if idx == 0 {
                dragItem.localObject = batch
            } else {
                // Supply stacked snapshot preview so UIKit naturally flocks all selected cards to the touch point!
                let snap = v.snapshotView(afterScreenUpdates: false)
                dragItem.previewProvider = {
                    let previewView = snap ?? UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 110))
                    let params = UIDragPreviewParameters()
                    params.backgroundColor = .clear
                    return UIDragPreview(view: previewView, parameters: params)
                }
            }
            items.append(dragItem)
        }
        return items
    }

    private func setBatchDragDimming(_ active: Bool) {
        UIView.animate(withDuration: active ? 0.14 : 0.20) {
            for fid in self.selectedFolderIDs {
                self.cellByID[fid]?.alpha = active ? 0.26 : 1.0
            }
            for did in self.selectedDocumentIDs {
                self.docCellByID[did]?.alpha = active ? 0.26 : 1.0
            }
        }
    }

    private func presentMoveModal(folderIDs: Set<UUID>, documentIDs: Set<UUID>) {
        guard !folderIDs.isEmpty || !documentIDs.isEmpty else { return }
        dismissPopovers(animated: false)
        activeMoveModal?.removeFromSuperview()
        let modal = HomeMoveModalOverlay(mode: .libraryItems(folderIDs: folderIDs, documentIDs: documentIDs))
        // V204 (#3c): nur bei GENAU EINER Auswahl zeigt das Fenster Art + grauen Namen.
        if folderIDs.count + documentIDs.count == 1 {
            if let did = documentIDs.first {
                modal.singleItemName = DocumentLibraryStore.shared.document(withID: did)?.name
                    ?? "Unbenanntes Notizbuch"
            } else if let fid = folderIDs.first {
                modal.singleItemName = HomeFolderStore.shared.folder(withID: fid)?.name
                    ?? "Unbenannter Ordner"
            }
        }
        modal.frame = bounds
        modal.onConfirmMoveItems = { [weak self, weak modal] targetFolderID in
            guard let self else { return }
            if self.activeMoveModal === modal { self.activeMoveModal = nil }
            modal?.dismissAnimated { [weak self] in
                self?.performMove(folderIDs: folderIDs, documentIDs: documentIDs, into: targetFolderID, exitSelection: true)
            }
        }
        modal.onDismiss = { [weak self, weak modal] in
            if self?.activeMoveModal === modal { self?.activeMoveModal = nil }
            modal?.dismissAnimated {}
        }
        addSubview(modal)
        activeMoveModal = modal
        modal.presentAnimated()
    }

    private func performMove(folderIDs: Set<UUID>, documentIDs: Set<UUID>, into targetFolderID: UUID?, exitSelection: Bool) {
        var movedCount = 0
        let targetKey = orderKey(for: targetFolderID)
        for fid in folderIDs {
            if HomeFolderStore.shared.moveFolder(id: fid, into: targetFolderID) {
                movedCount += 1
                if var list = displayedOrderByParent[targetKey], !list.contains(fid) {
                    list.append(fid)
                    displayedOrderByParent[targetKey] = list
                }
            }
        }
        if !documentIDs.isEmpty {
            DocumentLibraryStore.shared.moveDocuments(documentIDs, toParent: targetFolderID)
            movedCount += documentIDs.count
            for did in documentIDs {
                if var list = displayedOrderByParent[targetKey], !list.contains(did) {
                    list.append(did)
                    displayedOrderByParent[targetKey] = list
                }
            }
        }
        if exitSelection && isSelectionMode {
            setSelectionMode(false, animated: true)
        }
        syncFolderCells(animated: true)
        if movedCount > 0 {
            let destName = targetFolderID.flatMap { HomeFolderStore.shared.folder(withID: $0)?.name } ?? "Dokumente"
            let label = movedCount == 1 ? "1 Objekt" : "\(movedCount) Objekte"
            showToast("\(label) nach „\(destName)“ bewegt")
        }
    }

    private func pasteBatchClipboard(into targetParentID: UUID?, insertAfterID: UUID?, targetName: String? = nil) {
        let folderIDs = copiedBatchFolderIDs
        let docIDs = copiedBatchDocumentIDs
        var newlyAdded: [UUID] = []
        for fid in folderIDs {
            HomeFolderStore.shared.copyFolder(id: fid)
            if let pasted = HomeFolderStore.shared.pasteCopiedFolder(into: targetParentID) {
                newlyAdded.append(pasted.id)
                let targetKey = orderKey(for: targetParentID)
                if var list = displayedOrderByParent[targetKey], !list.contains(pasted.id) {
                    list.append(pasted.id)
                    displayedOrderByParent[targetKey] = list
                }
            }
        }
        let group = DispatchGroup()
        for did in docIDs {
            group.enter()
            DocumentLibraryStore.shared.duplicateDocument(id: did, into: targetParentID) { [weak self] pasted in
                if let pasted {
                    newlyAdded.append(pasted.id)
                    if let self {
                        let targetKey = self.orderKey(for: targetParentID)
                        if var list = self.displayedOrderByParent[targetKey], !list.contains(pasted.id) {
                            list.append(pasted.id)
                            self.displayedOrderByParent[targetKey] = list
                        }
                    }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self, !newlyAdded.isEmpty else { return }
            if targetParentID == self.currentFolderID {
                self.syncFolderCells(animated: true, insertAfterID: insertAfterID, newlyAddedIDs: newlyAdded)
            }
            if let targetName {
                self.showToast("\(newlyAdded.count) in „\(targetName)“ eingefügt")
            } else {
                self.showToast("\(newlyAdded.count) Objekte eingefügt")
            }
        }
    }

    @objc private func searchCompactTapped() {
        HomePencilHaptics.tap(in: searchCompactButton)
        isSearchExpandedInCompact = true
        setNeedsLayout()
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.78, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.layoutIfNeeded()
        } completion: { _ in
            self.searchField.becomeFirstResponder()
        }
    }

    @objc private func searchFieldDidEnd() {
        searchField.resignFirstResponder()
        if isSearchExpandedInCompact && (searchField.text ?? "").isEmpty {
            isSearchExpandedInCompact = false
            setNeedsLayout()
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0.15,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
    }

    @objc private func enterSelectionModeTapped() {
        HomePencilHaptics.tap(in: selectButton, strong: true)
        setSelectionMode(true, animated: true)
    }

    @objc private func exitSelectionModeTapped() {
        HomePencilHaptics.tap(in: selDoneButton, strong: true)
        setSelectionMode(false, animated: true)
    }

    @objc private func toggleSelectAllTapped() {
        HomePencilHaptics.tap(in: selectAllButton)
        let visibleFolders = Set(cellByID.keys)
        let visibleDocs = Set(docCellByID.keys)
        let totalVisible = visibleFolders.count + visibleDocs.count
        let allSelected = totalVisible > 0 && (selectedFolderIDs.count + selectedDocumentIDs.count) == totalVisible
        if allSelected {
            selectedFolderIDs.removeAll()
            selectedDocumentIDs.removeAll()
        } else {
            selectedFolderIDs = visibleFolders
            selectedDocumentIDs = visibleDocs
        }
        for (id, cell) in cellByID { cell.isMultiSelected = selectedFolderIDs.contains(id) }
        for (id, cell) in docCellByID { cell.isMultiSelected = selectedDocumentIDs.contains(id) }
        updateSelectionToolbarState()
    }

    @objc private func copySelectionTapped() {
        let total = selectedFolderIDs.count + selectedDocumentIDs.count
        guard total > 0 else { return }
        HomePencilHaptics.tap(in: selCopyButton, strong: true)
        if selectedFolderIDs.count == 1 && selectedDocumentIDs.isEmpty, let fid = selectedFolderIDs.first {
            copiedBatchFolderIDs.removeAll()
            copiedBatchDocumentIDs.removeAll()
            HomeFolderStore.shared.copyFolder(id: fid)
            let name = HomeFolderStore.shared.folder(withID: fid)?.name ?? "Ordner"
            showToast("„\(name)“ kopiert")
        } else if selectedDocumentIDs.count == 1 && selectedFolderIDs.isEmpty, let did = selectedDocumentIDs.first {
            copiedBatchFolderIDs.removeAll()
            copiedBatchDocumentIDs.removeAll()
            DocumentLibraryStore.shared.copiedDocumentID = did
            let name = DocumentLibraryStore.shared.document(withID: did)?.name ?? "Notizbuch"
            showToast("„\(name)“ kopiert")
        } else {
            copiedBatchFolderIDs = Array(selectedFolderIDs)
            copiedBatchDocumentIDs = Array(selectedDocumentIDs)
            showToast("\(total) Objekte kopiert")
        }
        setSelectionMode(false, animated: true)
    }

    @objc private func moveSelectionTapped() {
        guard !selectedFolderIDs.isEmpty || !selectedDocumentIDs.isEmpty else { return }
        HomePencilHaptics.tap(in: selMoveButton)
        presentMoveModal(folderIDs: selectedFolderIDs, documentIDs: selectedDocumentIDs)
    }

    @objc private func deleteSelectionTapped() {
        let folderIDs = selectedFolderIDs
        let docIDs = selectedDocumentIDs
        let total = folderIDs.count + docIDs.count
        guard total > 0 else { return }
        HomePencilHaptics.tap(in: selDeleteButton, strong: true)

        let title = total == 1 ? "Objekt in den Papierkorb?" : "\(total) Objekte in den Papierkorb?"
        let message = folderIDs.isEmpty
            ? "Die ausgewählten Dokumente werden in den Papierkorb verschoben."
            : "Ausgewählte Ordner und alle darin enthaltenen Dokumente werden gelöscht bzw. in den Papierkorb verschoben."
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "In den Papierkorb", style: .destructive) { [weak self] _ in
            guard let self else { return }
            if !folderIDs.isEmpty {
                var subtree = folderIDs
                var growing = true
                while growing {
                    growing = false
                    for f in HomeFolderStore.shared.allFolders {
                        if let pid = f.parentID, subtree.contains(pid), !subtree.contains(f.id) {
                            subtree.insert(f.id)
                            growing = true
                        }
                    }
                }
                DocumentLibraryStore.shared.moveDocumentsToTrash(inFolderIDs: subtree)
                for fid in folderIDs {
                    HomeFolderStore.shared.deleteFolderRecursively(id: fid)
                }
            }
            for did in docIDs {
                DocumentLibraryStore.shared.moveDocumentToTrash(id: did)
            }
            self.setSelectionMode(false, animated: true)
            self.syncFolderCells(animated: true)
            self.showToast(total == 1 ? "1 Objekt entfernt" : "\(total) Objekte entfernt")
        })
        (hostViewController ?? findNearestViewController())?.present(alert, animated: true)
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
        // V203 (#3d): the pill's WIDTH change must spring like every other size change —
        // a bare `setNeedsLayout()` snapped it ("keine Größenänderungs-Animation").
        setNeedsLayout()
        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.78, initialSpringVelocity: 0.16,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.layoutIfNeeded()
        }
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
        if let m = activeNotebookMenu {
            activeNotebookMenu = nil
            activeNotebookMenuAnchor = nil
            if animated { m.dismissAnimated() } else { m.removeFromSuperview() }
        }
        if let m = activeMoveModal {
            activeMoveModal = nil
            if animated { m.dismissAnimated {} } else { m.removeFromSuperview() }
        }
        // V201 (#3a/#3e): stars back to normal + stale grey click backgrounds gone.
        homeOverlaysChanged()
    }

    // MARK: - Actions

    @objc private func backTapped() {
        guard let cid = currentFolderID, !isNavigatingFolder, !isSelectionMode else { return }
        HomePencilHaptics.tap(in: backButton)
        let parent = HomeFolderStore.shared.folder(withID: cid)?.parentID
        navigateToFolder(parent, direction: .pop)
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
        // V191 (#12): Richer springy size-change animation when filter label changes width!
        pop.onSelectFilter = { [weak self, weak pop] choice in
            guard let self else { return }
            self.selectedFilter = choice
            self.filterButton.setTitle(choice.rawValue)
            self.filterButton.accessibilityLabel = "Filter: \(choice.rawValue)"
            self.syncFolderCells(animated: true)
            self.setNeedsLayout()
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
            if self.activeFilterPopover === pop { self.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        pop.onSelectSort = { [weak self, weak pop] sort in
            guard let self else { return }
            // V200 (#5f): the chosen sort takes effect IMMEDIATELY. The old code only persisted
            // the selection ("do NOT re-sort live") and the cached `displayedOrderByParent`
            // order even survived Home re-opens — "sortieren nach funktioniert nicht".
            self.selectedSort = sort
            HomeDocumentSort.persisted = sort
            self.displayedOrderByParent.removeAll()
            self.syncFolderCells(animated: true)
            self.setNeedsLayout()
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
            if self.activeFilterPopover === pop { self.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        pop.onDismiss = { [weak self, weak pop] in
            if self?.activeFilterPopover === pop { self?.activeFilterPopover = nil }
            pop?.dismissAnimated()
            self?.homeOverlaysChanged()
        }
        addSubview(pop)
        activeFilterPopover = pop
        pop.presentAnimated()
        homeOverlaysChanged()
    }

    @objc private func newTapped() {
        HomePencilHaptics.tap(in: newButton)
        if let existing = activeNewPopover {
            activeNewPopover = nil
            existing.dismissAnimated()
            return
        }
        dismissPopovers(animated: false)
        let anchor = newPillContainer.convert(newPillContainer.bounds, to: self)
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
            self?.homeOverlaysChanged()
        }
        addSubview(pop)
        activeNewPopover = pop
        pop.presentAnimated()
        homeOverlaysChanged()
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
    var canAcceptDocumentDrop: ((UUID, UUID) -> Bool)?
    var onDropDocument: ((UUID, UUID) -> Void)?

    var intrinsicContentWidth: CGFloat {
        let fit = label.sizeThatFits(CGSize(width: 280, height: 34))
        return min(260, ceil(fit.width) + 14)
    }

    init(folderID: UUID, title: String, isCurrent: Bool, isDark: Bool) {
        self.folderID = folderID
        self.isCurrent = isCurrent
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous

        // V190 (#9): Slightly larger folder name beside the back arrow.
        label.text = title
        label.font = isCurrent ? AppTheme.futuraDemi(21.0) : AppTheme.futuraMedium(18.5)
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        label.textColor = isCurrent
            ? (isDark ? UIColor(white: 0.96, alpha: 1) : UIColor(white: 0.11, alpha: 1))
            : (isDark ? UIColor.white.withAlphaComponent(0.60) : UIColor.black.withAlphaComponent(0.52))
        addSubview(label)

        // V191 (#12): Breadcrumbs are display-only (no top-tap back, no drag-out).
        isUserInteractionEnabled = false
        accessibilityLabel = title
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
        session.hasItemsConforming(toTypeIdentifiers: [
            HomeFolderCellView.dragTypeIdentifier,
            HomeNotebookCellView.dragTypeIdentifier
        ])
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        if let docDrag = session.items.first?.localObject as? HomeDraggedDocumentID {
            let ok = canAcceptDocumentDrop?(docDrag.id, folderID) ?? true
            if ok && !isDropActive { HomePencilHaptics.hoverEntered(in: self) }
            isDropActive = ok
            updateHighlight(animated: true)
            return UIDropProposal(operation: ok ? .move : .forbidden)
        }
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
        if let docDrag = session.items.first?.localObject as? HomeDraggedDocumentID {
            HomePencilHaptics.confirmImpact(in: self)
            onDropDocument?(docDrag.id, folderID)
            return
        }
        guard let draggedID = session.items.first?.localObject as? UUID else { return }
        HomePencilHaptics.confirmImpact(in: self)
        onDropFolder?(draggedID, folderID)
    }
}

// MARK: - Elongated Icon + Text Button (Filter & Neu) with Pencil Pro Hover + Haptics

final class HomeLabeledIconButton: UIControl {
    private let assetName: String
    private var systemSymbol: String?
    private let isDestructive: Bool
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let highlightLayer = UIView()
    private var isHovered = false

    /// V191 (#12): Collapses smoothly into a round `42×42` icon-only button in narrow windows.
    var isIconOnly: Bool = false {
        didSet {
            guard isIconOnly != oldValue else { return }
            // V203 (#3d): the label fades with the pill's size change instead of
            // snapping in/out mid-animation.
            if window != nil {
                UIView.animate(withDuration: 0.20, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.titleLabel.alpha = self.isIconOnly ? 0 : 1
                } completion: { _ in
                    self.titleLabel.isHidden = self.isIconOnly
                }
            } else {
                titleLabel.isHidden = isIconOnly
                titleLabel.alpha = isIconOnly ? 0 : 1
            }
            setNeedsLayout()
        }
    }

    var fullPreferredWidth: CGFloat {
        let txtW = ceil(titleLabel.sizeThatFits(CGSize(width: 180, height: 24)).width)
        return max(74, 14 + 19 + 7 + txtW + 15)
    }

    var preferredWidth: CGFloat {
        isIconOnly ? 42 : fullPreferredWidth
    }

    /// V213 (#5): Titel wechseln (Papierkorb: „Auswählen" ↔ „Alle auswählen/abwählen").
    func updateTitle(_ text: String) {
        titleLabel.text = text
        setNeedsLayout()
    }

    init(assetName: String, title: String, systemSymbol: String? = nil, isDestructive: Bool = false) {
        self.assetName = assetName
        self.systemSymbol = systemSymbol
        self.isDestructive = isDestructive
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
        addSubview(iconView)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(14.0)
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:title:)") }

    func setTitle(_ title: String) {
        titleLabel.text = title
        setNeedsLayout()
    }

    func setSystemSymbol(_ name: String) {
        systemSymbol = name
        refreshTheme()
    }

    override var isHighlighted: Bool {
        didSet {
            // V207 (#5): Presse-Feedback SOFORT beim Klick (wie der Einstellungen-
            // Button): Drücken = sofort sichtbar, Loslassen = federnd animiert.
            updateState(animated: !isHighlighted)
        }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        updateState(animated: true)
    }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        titleLabel.textColor = isDestructive
            ? UIColor.systemRed
            : (dark ? UIColor(white: 0.96, alpha: 1.0) : UIColor(white: 0.11, alpha: 1.0))
        // V208 (#8): wie HomeSquareIconButton — `compatibleWith: nil` statt traitCollection.
        if !assetName.isEmpty, let img = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            iconView.image = img.withRenderingMode(.alwaysOriginal)
        } else if let sym = systemSymbol {
            let cfg = UIImage.SymbolConfiguration(pointSize: 16.5, weight: .semibold)
            let tint = isDestructive ? UIColor.systemRed : AppTheme.penSelection
            iconView.image = UIImage(systemName: sym, withConfiguration: cfg)?
                .withTintColor(tint, renderingMode: .alwaysOriginal)
        }
        updateState(animated: false)
    }

        /// V202 (#3d): grey press background AND the WHOLE PILL's size animation — the V201
        /// code shrank only the inner button with a bare ease-out ("keine Größenänderungs-
        /// Animation, nur richtig hässliche normale Animation"). Now the entire pill
        /// (container + glass + shadow) springs smaller on press and bounces back.
    var pressScaleView: UIView?
    private func updateState(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        if isHighlighted {
            // V204 (#2b): deutlicher Helligkeits-Wechsel je Modus — dunkler Modus wird
            // HELLER, heller Modus DUNKLER („und heller werden oder dunkler").
            bg = (isDestructive ? UIColor.systemRed : (dark ? UIColor.white : UIColor.black))
                .withAlphaComponent(isDestructive ? 0.26 : (dark ? 0.30 : 0.20))
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.055)
        } else {
            bg = .clear
        }
        // V205 (#2a/#6): sanfter Puls (0.92 statt 0.84), beim NORMALEN Klick sichtbar
        // (0.12 s hinein — vorher haben sich beide 0.38-s-Animationen ausgelöscht), und
        // das GRAU blendet beim Loslassen LANGSAMER aus (0.55 s) als die Größe zurückspringt
        // (0.32 s, kaum Überschwingen statt Feder 0.52).
        let sc: CGFloat = isHighlighted ? 0.92 : 1.0
        let target = pressScaleView ?? self
        let applyTransform = {
            target.transform = CGAffineTransform(scaleX: sc, y: sc)
            self.iconView.transform = .identity
        }
        let applyBg = { self.highlightLayer.backgroundColor = bg }
        if animated {
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.32, delay: 0,
                           usingSpringWithDamping: isHighlighted ? 1.0 : 0.82,
                           initialSpringVelocity: isHighlighted ? 0 : 0.18,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: applyTransform)
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.55, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut],
                           animations: applyBg)
        } else {
            applyTransform()
            applyBg()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
        let iconSide: CGFloat = 19
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        if isIconOnly {
            iconView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            titleLabel.frame = .zero
        } else {
            iconView.center = CGPoint(x: 14 + iconSide * 0.5, y: bounds.midY)
            let textX = 14 + iconSide + 7
            titleLabel.frame = CGRect(x: textX, y: 0, width: max(10, bounds.width - textX - 12), height: bounds.height)
        }
    }
}

// MARK: - Square Icon Button (Einstellungen / Compact Search / Selection Done) with Rich Spring Haptics

private final class HomeSquareIconButton: UIControl {
    private let assetName: String
    private let tintWithInk: Bool
    private let iconSide: CGFloat
    private let systemSymbol: String?
    private let symbolWeight: UIImage.SymbolWeight
    private let symbolColor: UIColor?
    private let iconView = UIImageView()
    private let highlightLayer = UIView()
    private var isHovered = false
    /// V202 (#3d): the visual PILL (container + glass) that scales on press.
    var pressScaleView: UIView?

    init(assetName: String,
         tintWithInk: Bool,
         iconSide: CGFloat = 20,
         systemSymbol: String? = nil,
         symbolWeight: UIImage.SymbolWeight = .semibold,
         symbolColor: UIColor? = nil) {
        self.assetName = assetName
        self.tintWithInk = tintWithInk
        self.iconSide = iconSide
        self.systemSymbol = systemSymbol
        self.symbolWeight = symbolWeight
        self.symbolColor = symbolColor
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:tintWithInk:)") }

    override var isHighlighted: Bool {
        didSet {
            // V207 (#5): Presse-Feedback SOFORT beim Klick (wie der Einstellungen-
            // Button): Drücken = sofort sichtbar, Loslassen = federnd animiert.
            updateState(animated: !isHighlighted)
        }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        updateState(animated: true)
    }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        // V208 (#8): `compatibleWith: traitCollection` scheitert beim Init (Trait-Wechsel-
        // Fall wie V207 #9) — der Such-Knopf blieb leer bzw. zeigte das Apple-Symbol.
        // Jetzt IMMER `compatibleWith: nil` — bewiesen funktionsfähig (Bar-2-Icons).
        if !assetName.isEmpty, let img = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            let mode: UIImage.RenderingMode = tintWithInk ? .alwaysTemplate : .alwaysOriginal
            iconView.image = img.withRenderingMode(mode)
            if tintWithInk {
                iconView.tintColor = dark ? UIColor(white: 0.96, alpha: 1.0) : UIColor(white: 0.11, alpha: 1.0)
            }
        } else if let sym = systemSymbol {
            let cfg = UIImage.SymbolConfiguration(pointSize: iconSide * 0.88, weight: symbolWeight)
            let tint = symbolColor ?? (dark ? UIColor(white: 0.96, alpha: 1.0) : UIColor(white: 0.11, alpha: 1.0))
            iconView.image = UIImage(systemName: sym, withConfiguration: cfg)?
                .withTintColor(tint, renderingMode: .alwaysOriginal)
        }
        updateState(animated: false)
    }

    private func updateState(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        if isHighlighted {
            // V204 (#2b): dunkler Modus HELLER, heller Modus DUNKLER — deutlich sichtbar.
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.30 : 0.20)
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.12 : 0.065)
        } else {
            bg = .clear
        }
        // V205 (#2a/#6): siehe HomeLabeledIconButton — sanft (0.92), schnell sichtbar,
        // Grau-Ausblendung 0.55 s, kein starkes Ausschwingen.
        let sc: CGFloat = isHighlighted ? 0.92 : 1.0
        let target = pressScaleView ?? self
        let applyTransform = {
            target.transform = CGAffineTransform(scaleX: sc, y: sc)
            self.iconView.transform = .identity
        }
        let applyBg = { self.highlightLayer.backgroundColor = bg }
        if animated {
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.32, delay: 0,
                           usingSpringWithDamping: isHighlighted ? 1.0 : 0.82,
                           initialSpringVelocity: isHighlighted ? 0 : 0.18,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: applyTransform)
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.55, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut],
                           animations: applyBg)
        } else {
            applyTransform()
            applyBg()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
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
        // V191 (#11): Full-width edge-to-edge separator across the filter/sort menu rows.
        sectionDivider.frame = CGRect(x: padX, y: cy + 6, width: popW - padX * 2, height: 0.7)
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
    /// V201 (#3a): the overlay's REAL backdrop dim factor (0 when the backdrop is clear),
    /// used for adaptive star chrome behind the overlay.
    var backdropDimAlpha: CGFloat {
        backdrop.backgroundColor?.cgColor.alpha ?? 0
    }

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
        bubble.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.88, y: 0.88)
        // V191 (#6): No staggered per-tile pop-in animation — keep all tiles immediately visible.
        for tile in featuredButtons + secondaryButtons {
            tile.alpha = 1
            tile.transform = .identity
        }
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.10,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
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
        } else {
            // V204 (#2c): „Notizbuch" und „Ordner" haben STANDARDMÄSSIG keinen Hintergrund
            // (nur Hover/Druck zeigt eine Reaktion).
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

    // V204 (#8): STEP 1 of the import wizard — GENAU ZWEI Typen ("Aktuelles Dokument" /
    // "Dokument auswählen", KEIN PDF/Bild/Notizbuch), hinter der grünen "1" die Frage
    // "Welcher Importort?", beim Öffnen Apple-Lade-Spinner + Share-Inhalt-Analyse und bei
    // Nicht-Erkennung die Fehlermeldung exakt wie im "In Text umwandeln"-Fenster.
    // Die Auswahl löst weiterhin NICHTS aus (nur Schritt 1).
    private let stepBadge = UIView()
    private let stepBadgeLabel = UILabel()
    private let questionLabel = UILabel()
    private let selectionDivider = UIView()
    private let currentDocButton = ImportSourceOptionRow(title: "Aktuelles Dokument",
                                                         assetName: "G44DokumentImportierenFarbe")
    private let pickDocButton = ImportSourceOptionRow(title: "Dokument auswählen",
                                                      assetName: "G44InAnderemDokumentImportierenFarbe")
    private let activitySpinner = UIActivityIndicatorView(style: .large)
    /// V216 (#1): Lade-Fenster wie beim Export nach 3 s Spinning — MIT Kreuz (Import).
    private var importLoadingWindow: LoadingStatusWindowView?
    private var importLoadingWork: DispatchWorkItem?
    // V208 (#7): SCHRITT 2 unter der Trennlinie — „2" + Folgefrage + Inhalt.
    // Bei „Dokument auswählen" die EXAKTE Auswahl wie im Bewegen-Fenster (Baum aus
    // Ordnern/Notizbüchern, auf-/zuklappbar, auswählbar). Bei „Aktuelles Dokument" die
    // Typ-Auswahl „Als neue Seite einfügen"/„Als Bild einfügen" (B06-Icons). Mehr passiert
    // nicht („Mach mehr erstmal nicht").
    private let step2Badge = UIView()
    private let step2BadgeLabel = UILabel()
    private let step2QuestionLabel = UILabel()
    private let insertAsPageButton = ImportSourceOptionRow(title: "Als neue Seite einfügen",
                                                           assetName: "B02AlsNeueSeiteEinfuegenFarbe")
    private let insertAsImageButton = ImportSourceOptionRow(title: "Als Bild einfügen",
                                                            assetName: "G44AlsBildEinfuegenFarbe")
    // V211 (#3d): „das Scrollen auf Dokumenten der Auswahl muss funktionieren" — ein
    // PLAIN UIScrollView bricht Zeilen-Touches bei UIControl NICHT ab
    // (`touchesShouldCancel` = false bei UIControl) = Scrollen auf Dokumentzeilen ging
    // nicht. `MoveTreeScrollView` (Bewegen-Fenster) löst genau das.
    private let docTreeScroll = MoveTreeScrollView()
    // V211 (#3e): Schritt 3 „Welche Seite?" — Trennlinie + grüne 3 + Frage + 3 Karten
    // (Vor/Nach aktueller Seite = Seitenleisten-Icons, Letzte Seite = Import-Icon).
    private let step3Divider = UIView()
    private let step3Badge = UIView()
    private let step3BadgeLabel = UILabel()
    private let step3QuestionLabel = UILabel()
    private let positionAboveButton = ImportSourceOptionRow(title: "Vor aktueller Seite",
                                                            assetName: "G34SeiteOberhalbEinfuegenFarbe")
    private let positionBelowButton = ImportSourceOptionRow(title: "Nach aktueller Seite",
                                                            assetName: "G34SeiteUnterhalbEinfuegenFarbe")
    private let positionLastButton = ImportSourceOptionRow(title: "Letzte Seite",
                                                           assetName: "B02SeiteAmDokumentendeEinfuegenFarbe")
    private var insertPositionChoice: Int? = nil
    private var step3Visible = false
    // V213 (#3): grüner Import-Button — Optik EXAKT wie „Bewegen" im Bewegen-Fenster
    // (gefüllte Kapsel, AppTheme.penSelection, futuraDemi 16.5) + Apple-Lade-Spinner.
    private let importButton = UIButton(type: .system)
    private var importButtonShown = false
    private var importInFlight = false
    // V218 (#4): echter Import-Abbruch (rotes Kreuz des Lade-Fensters).
    var importCancelled = false
    private let importBlockerView = UIView()
    private var shareURL: URL?
    /// V243 (#4a): Geteilter Inhalt ist ein .goodnotes-Archiv → das Import-
    /// Fenster importiert dort NUR Seiten; „Als Bild einfügen" wird komplett
    /// ausgeblendet (man importiert Seiten, keine Bilder).
    private var shareIsGoodNotes = false
    /// Ausführung: (shareURL, Ziel-Dokument (nil = aktuelles), alsBild, Position).
    var onImportRequest: ((URL, UUID?, Bool, PageInsertPosition) -> Void)?
    private let headerMaskView = UIView()
    private var docTreeRows: [MoveTreeRowControl] = []
    /// V210 (#4): Schlüssel parallel zu `docTreeRows` („root"/„f-<id>"/„d-<id>") — der
    /// Merge läuft wie im Bewegen-Fenster über Identitäten, damit Zeilen beim Auf-/Zuklappen
    /// nicht instant den Inhalt tauschen (isHidden-Poppen).
    private var docTreeRowKeys: [String] = []
    /// Start-Y der Baumzeilen (in `layoutWindowContent` gesetzt) — die animierte
    /// Zwischenlayoutierung braucht denselben Anker.
    private var docTreeContentStartY: CGFloat = 0
    private var hasMultipleShareItems = false
    private enum Step2TreeKind {
        case root
        case folder(HomeFolderItem)
        case document(HomeDocumentItem)
    }
    private var treeKind: [Step2TreeKind] = []
    private var treeDepth: [Int] = []
    private var treeExpanded: [Bool] = []
    private var treeHasChildren: [Bool] = []
    private var selectedDocID: UUID?
    // V205 (#9): Fehler EXAKT wie „In Text umwandeln" (HandwritingConvertOverlayView):
    // Statuszeile + Okay direkt im Fenster-Body, großzügige Abstände — KEIN eigener
    // Rahmen/Kasten mehr.
    private let failureStatusLabel = UILabel()
    private let okayButton = RoundedActionButton(frame: .zero)
    private var shareAnalysisDone = false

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

        // V203 (#9): circled "1" (left) = step 1 of the wizard.
        stepBadge.backgroundColor = .clear
        stepBadge.layer.borderWidth = 1.6
        stepBadge.layer.borderColor = AppTheme.penSelection.cgColor
        stepBadge.layer.cornerRadius = 14
        stepBadge.isUserInteractionEnabled = false
        docTreeScroll.addSubview(stepBadge)
        stepBadgeLabel.text = "1"
        stepBadgeLabel.font = AppTheme.futuraDemi(14)
        stepBadgeLabel.textColor = AppTheme.penSelection
        stepBadgeLabel.textAlignment = .center
        stepBadgeLabel.isUserInteractionEnabled = false
        stepBadge.addSubview(stepBadgeLabel)

        // V204 (#8b): hinter der grünen "1" die Frage "Welcher Importort?".
        questionLabel.text = "Welcher Importort?"
        questionLabel.font = AppTheme.futuraDemi(16)
        questionLabel.textColor = AppTheme.ink
        questionLabel.textAlignment = .left
        questionLabel.isUserInteractionEnabled = false
        docTreeScroll.addSubview(questionLabel)

        selectionDivider.backgroundColor = AppTheme.border
        selectionDivider.isUserInteractionEnabled = false
        docTreeScroll.addSubview(selectionDivider)

        // V206 (#8): die Typenauswahl IST auswählbar (standardmäßig KEINE Auswahl) —
        // genau ein Typ kann gewählt werden (Radio-Verhalten), Auswahl bleibt Schritt 1.
        currentDocButton.isUserInteractionEnabled = true
        currentDocButton.addTarget(self, action: #selector(importOptionTapped(_:)),
                                   for: .touchUpInside)
        docTreeScroll.addSubview(currentDocButton)
        pickDocButton.isUserInteractionEnabled = true
        pickDocButton.addTarget(self, action: #selector(importOptionTapped(_:)),
                                for: .touchUpInside)
        docTreeScroll.addSubview(pickDocButton)
        updateImportSelectionChrome()

        // V208 (#7): Schritt-2-Elemente (unter der Trennlinie).
        step2Badge.backgroundColor = .clear
        step2Badge.layer.borderWidth = 1.6
        step2Badge.layer.borderColor = AppTheme.penSelection.cgColor
        step2Badge.layer.cornerRadius = 14
        step2Badge.isUserInteractionEnabled = false
        step2Badge.isHidden = true
        docTreeScroll.addSubview(step2Badge)
        step2BadgeLabel.text = "2"
        step2BadgeLabel.font = AppTheme.futuraDemi(14)
        step2BadgeLabel.textColor = AppTheme.penSelection
        step2BadgeLabel.textAlignment = .center
        step2BadgeLabel.isUserInteractionEnabled = false
        step2Badge.addSubview(step2BadgeLabel)
        step2QuestionLabel.font = AppTheme.futuraDemi(16)
        step2QuestionLabel.textColor = AppTheme.ink
        step2QuestionLabel.textAlignment = .left
        step2QuestionLabel.isUserInteractionEnabled = false
        step2QuestionLabel.isHidden = true
        docTreeScroll.addSubview(step2QuestionLabel)

        insertAsPageButton.isUserInteractionEnabled = true
        insertAsPageButton.addTarget(self, action: #selector(insertTypeTapped(_:)),
                                     for: .touchUpInside)
        insertAsPageButton.isHidden = true
        docTreeScroll.addSubview(insertAsPageButton)
        insertAsImageButton.isUserInteractionEnabled = true
        // V211 (#3e): Schritt-3-Karten — gleiche Gestaltung wie Schritt 2.
        // V213 (#3a): „Der Kreis bei Schritt 3 darf nicht gefärbt sein sondern so wie die
        // anderen" — Ring-Optik EXAKT wie Schritt 1/2 (klar + 1,6 pt grüne Kontur,
        // grüne Ziffer).
        step3Badge.backgroundColor = .clear
        step3Badge.layer.borderWidth = 1.6
        step3Badge.layer.borderColor = AppTheme.penSelection.cgColor
        step3Badge.layer.cornerRadius = 14
        step3BadgeLabel.text = "3"
        step3BadgeLabel.font = AppTheme.futuraDemi(14)
        step3BadgeLabel.textColor = AppTheme.penSelection
        step3BadgeLabel.textAlignment = .center
        step3Badge.addSubview(step3BadgeLabel)
        step3QuestionLabel.text = "Welche Seite?"
        step3QuestionLabel.font = AppTheme.futuraDemi(16)
        step3QuestionLabel.textColor = AppTheme.ink
        var impCfg = UIButton.Configuration.filled()
        impCfg.baseBackgroundColor = AppTheme.penSelection
        impCfg.baseForegroundColor = .white
        impCfg.title = "Importieren"
        impCfg.cornerStyle = .capsule
        impCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(16.5)
            return out
        }
        importButton.configuration = impCfg
        importButton.isHidden = true
        importButton.addTarget(self, action: #selector(importTapped), for: .touchUpInside)
        docTreeScroll.addSubview(importButton)

        [step3Divider, step3Badge, step3QuestionLabel, positionAboveButton,
         positionBelowButton, positionLastButton].forEach {
            $0.isHidden = true
            $0.alpha = 0
            docTreeScroll.addSubview($0)
        }
        step3Divider.backgroundColor = AppTheme.border
        positionAboveButton.tag = 0
        positionBelowButton.tag = 1
        positionLastButton.tag = 2
        [positionAboveButton, positionBelowButton, positionLastButton].forEach {
            $0.addTarget(self, action: #selector(insertPositionTapped(_:)), for: .touchUpInside)
        }
        insertAsImageButton.addTarget(self, action: #selector(insertTypeTapped(_:)),
                                      for: .touchUpInside)
        insertAsImageButton.isHidden = true
        docTreeScroll.addSubview(insertAsImageButton)

        // V209 (#6d): „wenn man scrollt soll sich das FENSTER bewegen und nicht die
        // Dokumente" — der Scroll trägt jetzt den GESAMTEN Fensterinhalt (Schritt 1 + 2);
        // alles bewegt sich gemeinsam. Über dem Scroll liegt eine opake Kopf-Maske.
        docTreeScroll.showsVerticalScrollIndicator = true
        docTreeScroll.showsHorizontalScrollIndicator = false
        docTreeScroll.backgroundColor = .clear
        docTreeScroll.isScrollEnabled = true
        // V210 (#4): „Klick-Effekt bei allen Typen verzögert" — EXAKT wie im Bewegen-
        // Fenster (`treeScroll.delaysContentTouches = false`): der Press-Flash startet
        // beim Touch-Down, nicht erst nach dem Scroll-Erkennungs-Delay.
        docTreeScroll.delaysContentTouches = false
        docTreeScroll.alwaysBounceVertical = false
        docTreeScroll.contentInsetAdjustmentBehavior = .never
        panelClip.addSubview(docTreeScroll)
        headerMaskView.backgroundColor = AppTheme.surface
        panelClip.addSubview(headerMaskView)

        // V204 (#8c): Apple-Lade-Spinner mittig während der Share-Inhalt-Analyse.
        activitySpinner.color = AppTheme.ink
        activitySpinner.hidesWhenStopped = true
        // V221 (#5): „Spinner+Abdunklung VOR das Fenster (aktuell dahinter)" — der
        // Spinner hängt jetzt ÜBER dem Fenster (self-Ebene), nicht mehr darin/dahinter.
        addSubview(activitySpinner)

        // V205 (#9): Fehler-Body EXAKT wie „In Text umwandeln" — Statuszeile + Okay
        // direkt im Panel (kein innerer Rahmen), wie dort: Label zentriert, 22 pt Abstand,
        // Okay 180×44 mittig.
        failureStatusLabel.text = "Diese Datei kann nicht importiert werden"
        failureStatusLabel.font = AppTheme.futuraDemi(15)
        failureStatusLabel.textColor = AppTheme.ink
        failureStatusLabel.textAlignment = .center
        failureStatusLabel.numberOfLines = 0
        failureStatusLabel.isHidden = true
        panelClip.addSubview(failureStatusLabel)

        okayButton.setLabel("Okay", destructive: false)
        okayButton.addTarget(self, action: #selector(okayTapped), for: .touchUpInside)
        okayButton.isHidden = true
        panelClip.addSubview(okayButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.titleLabel.textColor = AppTheme.ink
            self.headerDivider.backgroundColor = AppTheme.border
            self.selectionDivider.backgroundColor = AppTheme.border
        }
    }

    /// V206 (#8d): „Aktuelles Dokument" ist NUR in einem Dokument anklickbar — im
    /// Hauptmenü abgedunkelt und nicht bedienbar.
    var isInDocument: Bool = false {
        didSet {
            currentDocButton.alpha = isInDocument ? 1 : 0.38
            currentDocButton.isUserInteractionEnabled = isInDocument
            if !isInDocument, currentDocButton.isSelectedMode {
                currentDocButton.isSelected = false
                updateImportSelectionChrome()
            }
        }
    }

    private var selectedImportOption: UIView?

    @objc private func importOptionTapped(_ sender: UIControl) {
        // Radio: genau ein Typ auswähltbar, Abwählen geht nicht per Tap.
        // V207 (#8d): `AccessoryButton` kennt `isSelectedMode` — `isSelected` (UIControl-
        // Basis) ließ die Auswahl nie GRÜN werden („lassen sich immer noch keine Typen
        // auswählen die dann grün werden wie bei den Radierer Typen").
        let typeChanged = selectedImportOption !== sender
        // V219 (#4): „beim erneuten Anklicken eines Typs der schon ausgewählt ist
        // soll da nichts mehr scrollen" — Re-Tap = KEIN Rebuild, KEIN Layout, KEIN
        // Offset-Clamp = gar nichts bewegt sich.
        guard typeChanged else { return }
        selectedImportOption = sender
        currentDocButton.isSelectedMode = (sender === currentDocButton)
        pickDocButton.isSelectedMode = (sender === pickDocButton)
        // V223 (#2): „Typ-Auswahlen ruckeln/sind langsam" — die leichte Arbeit läuft
        // jetzt SOFORT in der Tap-Welle zusammen mit dem grünen Zustand (kein
        // Next-Frame-Hop, keine zweite Animationswelle). Nur die schwere Baum-Arbeit
        // bleibt in `updateStep2`/`updateStep2AndRefresh` asynchron deferred.
        // V210 (#4): „Wenn man den Typ wechselt dann setzte den Zweiten Schritt zurück"
        // — Dokument-Auswahl, Einfüge-Modus und Baum-Grün werden geleert.
        selectedDocID = nil
        insertAsPageButton.isSelectedMode = false
        insertAsImageButton.isSelectedMode = false
        for (i, row) in docTreeRows.enumerated() where i < treeKind.count {
            configureTreeRow(row, at: i)
        }
        updateImportSelectionChrome()
        updateImportButtonVisibility(commitLayout: false)
        // V212 (#3a) / V218 (#8): KEIN Auto-Scroll.
        updateStep2(scrollToTitle: false)
    }

    // MARK: - V208 (#7): Schritt 2

    @objc private func insertTypeTapped(_ sender: UIControl) {
        // V208 (#7c): Typ-Auswahl „Als neue Seite einfügen"/„Als Bild einfügen" — Radio.
        guard sender !== insertAsImageButton || !hasMultipleShareItems else { return }
        // V219 (#4): Re-Tap auf den schon gewählten Typ = kein Rebuild/Scroll.
        // V220 (#6): „Manchmal erscheint das mit wo es eingefügt werden soll gar nicht
        // erst" — der Guard hatte bei vorab gesetzter Auswahl `setStep3Visible` nie
        // laufen lassen. Jetzt wird Schritt 3/beim Import-Button-Status BEI JEDEM TAP
        // konsistent gesetzt; nur die schwere Arbeit bleibt beim Re-Tap aus.
        let alreadySelected2 = (sender === insertAsPageButton && insertAsPageButton.isSelectedMode)
            || (sender === insertAsImageButton && insertAsImageButton.isSelectedMode)
        if alreadySelected2 {
            setStep3Visible(sender === insertAsPageButton)
            updateImportSelectionChrome()
            updateImportButtonVisibility()
            return
        }
        insertAsPageButton.isSelectedMode = (sender === insertAsPageButton)
        insertAsImageButton.isSelectedMode = (sender === insertAsImageButton)
        // V211 (#3e): bei „Als neue Seite einfügen" Trennlinie + Schritt 3 „Welche
        // Seite?" (überblenden), bei „Als Bild" wieder aus.
        insertPositionChoice = nil
        positionAboveButton.isSelectedMode = false
        positionBelowButton.isSelectedMode = false
        positionLastButton.isSelectedMode = false
        setStep3Visible(sender === insertAsPageButton)
        updateImportSelectionChrome()
        // V218 (#8): KEIN Scroll bei Typ-Taps (auch nicht beim ersten — „rutscht
        // das komisch weg"). Nur der Zustand wechselt.
        // V213 (#3e): bei „Als Bild einfügen" erscheint der Import-Button SOFORT fest
        // unten (kein Scroll-Rahmen), sonst erst nach Positionswahl/Dokumentwahl.
        updateImportButtonVisibility()
    }

    @objc private func insertPositionTapped(_ sender: UIControl) {
        HomePencilHaptics.tap(in: sender)
        insertPositionChoice = sender.tag
        positionAboveButton.isSelectedMode = (sender === positionAboveButton)
        positionBelowButton.isSelectedMode = (sender === positionBelowButton)
        positionLastButton.isSelectedMode = (sender === positionLastButton)
        updateImportSelectionChrome()
        // V213 (#3d): nach der Schritt-3-Wahl taucht der grüne Import-Button darunter auf.
        // V221 (#5): NUR hier („als neue Seite" NACH Schritt 3) wird runter gescrollt —
        // V216 (G2) hatte den Scroll komplett entfernt, gewünscht ist er nur in DIESEM Fall.
        updateImportButtonVisibility(scrollToButton: true)
    }

    /// V211 (#3g): erscheinende/verschwindende Inhalte schön überblenden statt hart
    /// schalten; die Layout-Höhe zieht der Content-Offset-Clamp in layoutSubviews nach.
    private func setStep3Visible(_ visible: Bool) {
        guard visible != step3Visible else { return }
        step3Visible = visible
        let views = [step3Divider, step3Badge, step3QuestionLabel, positionAboveButton,
                     positionBelowButton, positionLastButton]
        if visible {
            views.forEach { $0.isHidden = false }
        }
        setNeedsLayout()
        layoutIfNeeded()
        // V223 (#2): „Klick in Schritt 2 → Schritt 3 erscheint → wird immer noch nicht
        // runtergescrollt" — BEI JEDEM Erscheinen von Schritt 3 an das Ende scrollen
        // (dieselbe Formel wie `updateImportButtonVisibility`, inkl. contentInset-
        // Reserve — sonst landet man 88 pt zu hoch).
        if visible {
            let maxOffset = max(0, docTreeScroll.contentSize.height
                                   + docTreeScroll.contentInset.bottom
                                   - docTreeScroll.bounds.height)
            if maxOffset > 0, abs(docTreeScroll.contentOffset.y - maxOffset) > 1 {
                docTreeScroll.setContentOffset(CGPoint(x: 0, y: maxOffset), animated: true)
            }
        }
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            views.forEach { $0.alpha = visible ? 1 : 0 }
        } completion: { _ in
            if !visible { views.forEach { $0.isHidden = true } }
        }
    }

    /// V211 (#3c): sanft hochscrollen, bis der Schritt-2-Titel ganz oben im Fenster sitzt
    /// (unter der Titelleiste) — KEIN Springen.
    private func scrollToStep2Title(animated: Bool) {
        guard !step2Badge.isHidden else { return }
        let headerH: CGFloat = 62
        let target = max(0, step2Badge.frame.minY - headerH - 8)
        let maxOffset = max(0, docTreeScroll.contentSize.height - docTreeScroll.bounds.height)
        let clamped = min(target, maxOffset)
        guard abs(docTreeScroll.contentOffset.y - clamped) > 1 else { return }
        docTreeScroll.setContentOffset(CGPoint(x: 0, y: clamped), animated: animated)
    }

    private func updateStep2(scrollToTitle: Bool = false) {
        // V212 (#3a/#3f/#3g): Auswahl-Optik SOFORT; Baum-Arbeit wahlweise deferred
        // (kein Ruckeln im Tap); JEDER Layout-Wechsel animiert („weniger Inhalt … soll
        // es nicht springt sondern smooth hoch scrollt") + Überblenden statt Hartschalt.
        let selCurrent = currentDocButton.isSelectedMode
        let selPick = pickDocButton.isSelectedMode
        let nowStep2Visible = (selCurrent || selPick)
        let wasStep2Visible = !step2Badge.isHidden
        step2Badge.isHidden = !nowStep2Visible
        step2QuestionLabel.isHidden = !nowStep2Visible
        insertAsPageButton.isHidden = !selCurrent
        // V243 (#4a): „Als Bild einfügen" bei .goodnotes WEG — dort werden
        // Seiten importiert, keine Bilder.
        insertAsImageButton.isHidden = !selCurrent || shareIsGoodNotes
        if !selCurrent {
            // Step 3 gehört zu „Als neue Seite einfügen" — bei Wechsel des Schritt-1-Typs aus.
            if step3Visible { setStep3Visible(false) }
        }
        // V209 (#6d): `docTreeScroll` trägt jetzt den Fensterinhalt — er wird NIE versteckt;
        // im „Dokument auswählen"-Zweig werden die Zeilen ein-/ausgeblendet.
        if selCurrent {
            // V243 (#4a): Bei .goodnotes gibt es nur Seiten — Frage und
            // Auswahl spiegeln das wider.
            step2QuestionLabel.text = shareIsGoodNotes
                ? "Als neue Seite?" : "Als neue Seite oder als Bild?"
            // V208 (#7d): „Als Bild einfügen" abgedunkelt transparent, wenn der geteilte
            // Inhalt aus mehreren Seiten/Bildern besteht.
            insertAsImageButton.alpha = hasMultipleShareItems ? 0.35 : 1.0
            insertAsImageButton.isUserInteractionEnabled = !hasMultipleShareItems
            if shareIsGoodNotes {
                // V243 (#4a): Einziger Modus = Seite → direkt vorausgewählt
                // und Schritt 3 (Position) sofort sichtbar; „Als Bild" gibt es
                // hier nicht, es gibt also nichts anderes zu wählen.
                insertAsPageButton.isSelectedMode = true
                insertAsImageButton.isSelectedMode = false
                if !step3Visible { setStep3Visible(true) }
            } else {
                // V220 (#6): „manchmal ist bei Schritt 2 bereits vorgewählt was es sein
                // soll. Manchmal erscheint das mit wo es eingefügt werden soll gar nicht
                // erst" — KEINE Vorauswahl mehr (sie verhinderte Schritt 3 über den
                // Re-Tap-Guard). Der Nutzer wählt selbst, dann erscheint Schritt 3 IMMER.
                insertAsImageButton.isSelectedMode = false
                insertAsPageButton.isSelectedMode = false
            }
            for row in docTreeRows { row.isHidden = true }
        } else if selPick {
            step2QuestionLabel.text = "Welches Dokument?"
        } else {
            for row in docTreeRows { row.isHidden = true }
        }
        let finish = { [weak self] in
            guard let self else { return }
            // V212 (#3a): die schwere Baum-Arbeit gehört hierher (deferred möglich) und
            // läuft OHNE Implizit-Animationen — sie war das „ruckelnde" Element im Tap.
            // V215 (#2): „Typen immer noch verzögert und laggy" — die Baum-Arbeit
            // läuft im nächsten Runloop-Tick (Tap sofort flüssig), danach animiertes
            // Layout der Zeilen.
            if selPick {
                DispatchQueue.main.async {
                    // V216 (G2): „beim ersten Mal anklicken der Typen rutscht das neue
                    // darunter komisch" — KEINE animierte Layout-Verschiebung mehr, nur
                    // ein sauberer Einblend-Fade des Baums.
                    UIView.performWithoutAnimation {
                        self.buildDocTreeIfNeeded()
                        self.rebuildTreeRows()
                        self.setNeedsLayout()
                        self.layoutIfNeeded()
                    }
                    self.docTreeScroll.alpha = 0
                    UIView.animate(withDuration: 0.2, delay: 0,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        self.docTreeScroll.alpha = 1
                    }
                }
            }
            let fadeViews: [UIView] = [self.step2Badge, self.step2QuestionLabel,
                                       self.insertAsPageButton, self.insertAsImageButton]
            if !wasStep2Visible && nowStep2Visible {
                // V219 (#4): „beim ersten Mal anklicken der Typen rutscht das neue
                // darunter komisch" — beim ERSTEN Erscheinen verschiebt sich NICHTS
                // (kein animiertes Layout-Slide): alles steht sofort, nur weiches
                // Einblenden. Erst spätere Wechsel animieren weich.
                fadeViews.forEach { $0.alpha = 0 }
                UIView.performWithoutAnimation {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
                UIView.animate(withDuration: 0.22, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                    fadeViews.forEach { v in
                        if v === self.insertAsImageButton { return }
                        v.alpha = 1
                    }
                    if self.insertAsImageButton.alpha < 0.9 {
                        self.insertAsImageButton.alpha = self.hasMultipleShareItems ? 0.35 : 1.0
                    } else {
                        self.insertAsImageButton.alpha = 1
                    }
                }
            } else {
                // V212 (#3f/g): Layout + Sichtbarkeit ÜBERBLENDET (kein Springen).
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
            if scrollToTitle {
                self.scrollToStep2Title(animated: true)
            }
        }
        // V213 (#3b): „immer noch leicht ruckelig und verzögert" — alles SYNCHRON im
        // Tap-Event: die Baum-Zeilen sind beim Öffnen vorbereitet (Prebuild in
        // `beginShareAnalysis`), `rebuildTreeRows` ist damit ein Key-Merge ohne
        // Änderung = kein Frame-Hitch und kein Verzug mehr.
        finish()
    }

    private func buildDocTreeIfNeeded() {
        // V210 (#4): der Key-Merge (`updateTreeRowsCore`/`rebuildFlatTree`) baut die
        // Sichtliste jetzt JEDS MAL frisch aus den Stores — hier bleibt nur das
        // einmalige Vorbelegen der Expanded-Zustände (Wurzel aufgeklappt).
        if treeExpanded.isEmpty { treeExpanded = [true] }
    }

    private func appendChildren(of folderID: UUID?, depth: Int) {
        let folders = HomeFolderStore.shared.allFolders
            .filter { $0.parentID == folderID }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let docs = DocumentLibraryStore.shared.documents
            .filter { $0.parentID == folderID && !$0.isTrashed }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for f in folders {
            treeKind.append(.folder(f))
            treeDepth.append(depth)
            treeExpanded.append(false)
            let hasKids = HomeFolderStore.shared.allFolders.contains { $0.parentID == f.id } ||
                DocumentLibraryStore.shared.documents.contains { $0.parentID == f.id }
            treeHasChildren.append(hasKids)
        }
        for d in docs {
            treeKind.append(.document(d))
            treeDepth.append(depth)
            treeExpanded.append(false)
            treeHasChildren.append(false)
        }
    }

    private func configureTreeRow(_ row: MoveTreeRowControl, at index: Int) {
        let depth = treeDepth[index]
        let expanded = treeExpanded[index]
        let hasKids = treeHasChildren[index]
        switch treeKind[index] {
        case .root:
            row.configureRoot(title: "Dokumente", fits: true, selected: false)
        case .folder(let f):
            row.configureFolder(f, depth: depth, hasChildren: hasKids,
                                expanded: expanded, fits: true, selected: false)
        case .document(let d):
            row.configureDocument(d, depth: depth, fits: true, selected: selectedDocID == d.id)
        }
    }

    private func handleTreeRowTap(at index: Int) {
        guard index >= 0 && index < treeKind.count else { return }
        switch treeKind[index] {
        case .root:
            // V213 (#3c): „Ganz oben selbst die Dokumente darf man nicht zuklappen
            // können" — die Wurzel-Zeile ist immer aufgeklappt, Tap tut nichts.
            break
        case .folder(let f):
            folderExpandedState[f.id] = !(folderExpandedState[f.id] ?? false)
            animateTreeChange()
        case .document(let d):
            selectedDocID = (selectedDocID == d.id) ? nil : d.id
            for (i, row) in docTreeRows.enumerated() { configureTreeRow(row, at: i) }
            // V211 (#3c): „Nachdem man Dokument auswählt scrollt automatisch leicht hoch,
            // sodass der Titel von Schritt 2 ganz oben im Fenster ist."
            if selectedDocID != nil {
                // V221 (#5): NUR bei „als neue Seite" nach Schritt 3 wird gescrollt —
                // beim Dokument-Wählen bleibt das Fenster stehen.
                updateImportButtonVisibility()
            } else {
                updateImportButtonVisibility()
            }
        }
    }

    /// V209 (#6c): Ordner auf-/zuklappen weich animiert (kein hartes Umherfallen der Zeilen).
    /// V210 (#4): „Einfach vom Bewegen-Fenster die Animationen kopieren" — EXAKT die
    /// Height-Glide-Mechanik aus `HomeMoveModalOverlay.animateRowChanges`: eingesetzte
    /// Zeilen falten an ihrem Endslot aus h=0 aus, entfernte falten auf h=0 ein, die
    /// Scroll-Höhe bleibt während der Animation stehen (kein Offset-Clamp = kein Springen).
    private func animateTreeChange() {
        var oldFrames: [ObjectIdentifier: CGRect] = [:]
        for row in docTreeRows { oldFrames[ObjectIdentifier(row)] = row.frame }
        let oldContentHeight = docTreeScroll.contentSize.height

        let (insertedRows, removedRows) = updateTreeRowsCore()

        guard !insertedRows.isEmpty || !removedRows.isEmpty else {
            removedRows.forEach { $0.removeFromSuperview() }
            setNeedsLayout()
            layoutIfNeeded()
            return
        }
        let insertedSet = Set(insertedRows.map { ObjectIdentifier($0) })
        for row in insertedRows { row.alpha = 0 }
        layoutDocTreeRows(collapsed: insertedSet, keepContentHeight: oldContentHeight)
        for row in docTreeRows {
            if insertedSet.contains(ObjectIdentifier(row)) { continue }
            if let old = oldFrames[ObjectIdentifier(row)] { row.frame = old }
        }
        UIView.animate(withDuration: 0.32, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
            for row in insertedRows { row.alpha = 1 }
            for row in removedRows {
                var f = row.frame
                f.size.height = 0
                row.frame = f
            }
            self.layoutDocTreeRows(collapsed: [], keepContentHeight: oldContentHeight)
        } completion: { _ in
            removedRows.forEach { $0.removeFromSuperview() }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    private func treeKey(at index: Int) -> String {
        switch treeKind[index] {
        case .root: return "root"
        case .folder(let f): return "f-\(f.id.uuidString)"
        case .document(let d): return "d-\(d.id.uuidString)"
        }
    }

    /// Baut die flache Sichtliste neu auf (Model) ohne Zeilen anzufassen.
    private func rebuildFlatTree() {
        treeKind = [.root]
        treeDepth = [0]
        treeExpanded = [treeExpanded.first ?? true]
        treeHasChildren = [true]
        // V210 (#4): wie im Bewegen-Fenster klappbar — nur wenn die Wurzel aufgeklappt
        // ist, hängen ihre Kinder darunter.
        if treeExpanded.first == true {
            rebuildAppendChildren(of: nil, depth: 1)
        }
    }

    /// V210 (#4): Merge über Schlüssel — EXAKTE Struktur des Bewegen-Fensters
    /// (`HomeMoveModalOverlay.animateRowChanges`): wiederverwendbare Zeilen behalten ihre
    /// Identität, entfernte/eingesetzte Zeilen fallen `animateTreeChange` zum Aus-/Einfalten
    /// in die Hände. Liefert (inserted, removed) für die Animation.
    @discardableResult
    private func updateTreeRowsCore() -> (inserted: [MoveTreeRowControl], removed: [MoveTreeRowControl]) {
        rebuildFlatTree()
        let oldByKey: [String: MoveTreeRowControl] = {
            var map: [String: MoveTreeRowControl] = [:]
            for (key, row) in zip(docTreeRowKeys, docTreeRows) { map[key] = row }
            return map
        }()
        var merged: [MoveTreeRowControl] = []
        var mergedKeys: [String] = []
        var inserted: [MoveTreeRowControl] = []
        for i in treeKind.indices {
            let key = treeKey(at: i)
            let row: MoveTreeRowControl
            if let existing = oldByKey[key] {
                row = existing
            } else {
                row = MoveTreeRowControl()
                row.onTapRow = { [weak self, weak row] in
                    guard let self, let row else { return }
                    self.handleTreeRowTap(at: self.docTreeRows.firstIndex(of: row) ?? 0)
                }
                docTreeScroll.addSubview(row)
                inserted.append(row)
            }
            row.isHidden = false
            merged.append(row)
            mergedKeys.append(key)
        }
        let newSet = Set(mergedKeys)
        let removed = docTreeRows.filter { row in
            guard let idx = docTreeRows.firstIndex(of: row) else { return true }
            return !newSet.contains(docTreeRowKeys[idx])
        }
        docTreeRows = merged
        docTreeRowKeys = mergedKeys
        for (i, row) in docTreeRows.enumerated() { configureTreeRow(row, at: i) }
        return (inserted, removed)
    }

    private func rebuildTreeRows() {
        let (inserted, removed) = updateTreeRowsCore()
        for row in removed { row.removeFromSuperview() }
        _ = inserted
        setNeedsLayout()
    }

    /// Zeilenframes wie im Bewegen-Fenster: kollabierte Zeilen h=0 OHNE Lücke.
    @discardableResult
    private func layoutDocTreeRows(collapsed: Set<ObjectIdentifier>, keepContentHeight: CGFloat? = nil) -> CGFloat {
        let w = docTreeScroll.bounds.width
        let rowH: CGFloat = 46
        var ry: CGFloat = docTreeContentStartY + 8
        for row in docTreeRows {
            // V219 (#4): verborgene Zeilen zählen NICHT (sie ließen sonst die
            // Scroll-Höhe aufblasen = „unten geclipt"/leeres Scroll-Feld).
            if row.isHidden { continue }
            if collapsed.contains(ObjectIdentifier(row)) {
                row.frame = CGRect(x: 12, y: ry, width: max(80, w - 24), height: 0)
            } else {
                row.frame = CGRect(x: 12, y: ry, width: max(80, w - 24), height: rowH)
                ry += rowH + 2
            }
        }
        if let keepContentHeight {
            docTreeScroll.contentSize = CGSize(width: w, height: max(ry + 10, keepContentHeight))
        }
        return ry
    }

    private func rebuildAppendChildren(of folderID: UUID?, depth: Int) {
        // Sichtbare Zeilen gemäß Expanded-Zuständen neu aufbauen (Rekursion über Tiefe).
        let folders = HomeFolderStore.shared.allFolders
            .filter { $0.parentID == folderID }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let docs = DocumentLibraryStore.shared.documents
            .filter { $0.parentID == folderID && !$0.isTrashed }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for f in folders {
            let hasKids = HomeFolderStore.shared.allFolders.contains { $0.parentID == f.id } ||
                DocumentLibraryStore.shared.documents.contains { $0.parentID == f.id }
            let expanded = expandedStateForFolder(f.id)
            treeKind.append(.folder(f))
            treeDepth.append(depth)
            treeExpanded.append(expanded)
            treeHasChildren.append(hasKids)
            if expanded { rebuildAppendChildren(of: f.id, depth: depth + 1) }
        }
        for d in docs {
            treeKind.append(.document(d))
            treeDepth.append(depth)
            treeExpanded.append(false)
            treeHasChildren.append(false)
        }
    }

    private var folderExpandedState: [UUID: Bool] = [:]
    private func expandedStateForFolder(_ id: UUID) -> Bool {
        folderExpandedState[id] ?? false
    }

    /// V213 (#3): grüner Import-Button — erscheint, sobald alles gewählt ist.
    /// „Als Bild einfügen" = fest unten („nicht als scrolling Frame sondern einfach unten
    /// auf"), „Als neue Seite" = nach Schritt-3-Wahl unter dem Inhalt, „Dokument
    /// auswählen" = nach der Notizbuch-Wahl unter dem Baum — in beiden Fällen wird zu
    /// ihm hin gescrollt.
    private func updateImportButtonVisibility(scrollToButton: Bool = false,
                                              commitLayout: Bool = true) {
        let current = selectedImportOption === currentDocButton
        let imageMode = current && insertAsImageButton.isSelectedMode
        let pageMode = current && insertAsPageButton.isSelectedMode
        let pickMode = selectedImportOption === pickDocButton
        let ready = imageMode || (pageMode && insertPositionChoice != nil) ||
            (pickMode && selectedDocID != nil)
        guard ready, shareURL != nil, !importInFlight else {
            if !importInFlight {
                // V215 (#2): Button wird weich AUSgeblendet statt hart zu verschwinden.
                importButtonShown = false
                UIView.animate(withDuration: 0.18, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.importButton.alpha = 0
                } completion: { _ in
                    if !self.importButtonShown { self.importButton.isHidden = true }
                }
            }
            return
        }
        let wasHidden = importButton.isHidden
        importButton.isHidden = false
        if wasHidden {
            importButton.alpha = 0
            // V215 (#2): Button wird weich EINgeblendet.
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.importButton.alpha = 1
            }
        }
        importButtonShown = true
        // V214 (#2): Button sitzt IMMER fest unten („unten bleiben, nicht mit ins
        // Scroll-Frame") — Layout-Commit gebündelbar (Tap-Jank).
        if commitLayout {
            setNeedsLayout()
            layoutIfNeeded()
        }
        // V221 (#5): „NUR bei Schritt 2 ‚als neue Seite hinzufügen' nach Schritt 3 mit
        // runter scrollen" — sanft nach unten zum grünen Import-Button; in allen
        // anderen Fällen bleibt das Fenster stehen (kein Scroll).
        if scrollToButton {
            // V222 (#3): „Klickt man dann Schritt 3 etwas an, dann taucht unten wieder
            // der Importieren-Knopf auf, dann muss man nochmal runter scrollen, damit
            // Schritt 3 wieder über dem Importieren-Knopf ist." — ROOT CAUSE: es wurde
            // auf `contentSize.height - bounds.height` gescrollt. Weil der Scroll-
            // Inhalt aber `contentInset.bottom` (88 pt, sobald der Knopf sichtbar ist,
            // sonst 16 pt) als Reserve trägt, endet das Scrollbare ERST bei
            // `contentSize.height + inset - bounds` — man landete 88 pt zu hoch und
            // musste ein zweites Mal scrollen.
            let maxOffset = max(0, docTreeScroll.contentSize.height
                                   + docTreeScroll.contentInset.bottom
                                   - docTreeScroll.bounds.height)
            if maxOffset > 0, abs(docTreeScroll.contentOffset.y - maxOffset) > 1 {
                docTreeScroll.setContentOffset(CGPoint(x: 0, y: maxOffset), animated: true)
            }
        }
    }

    /// V216 (#1): Apple-Spinner dreht > 3 s → Lade-Fenster wie beim Export (mit Kreuz).
    private func noteImportSpinnerStarted(title: String) {
        importLoadingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activitySpinner.isAnimating else { return }
            let win = LoadingStatusWindowView(frame: self.bounds, title: title,
                                              showsCloseButton: true)
            win.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            win.alpha = 0
            win.onClose = { [weak self] in
                // V218 (#4): „der rote Kreuz Button muss klappen" — WIRKLICH abbrechen:
                // Abbruch-Flag für die Import-Loop, Fenster weg, Modal zurücksetzen.
                self?.importCancelled = true
                self?.importLoadingWork?.cancel()
                if let w = self?.importLoadingWindow {
                    self?.importLoadingWindow = nil
                    w.dismissView()
                }
                self?.finishImport(success: false)
            }
            self.addSubview(win)
            // V238 (#9): Garantierte Reihenfolge — Abdunklung < Apple-Spinner
            // < schwarze Lade-Box (vorher konnte der Spinner über der Box landen).
            self.bringSubviewToFront(self.importBlockerView)
            self.bringSubviewToFront(self.activitySpinner)
            self.bringSubviewToFront(win)
            win.beginSweeping()
            UIView.animate(withDuration: 0.2) { win.alpha = 1 }
            self.importLoadingWindow = win
        }
        importLoadingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// V218 (#4): echter Fortschritt ins Lade-Fenster („Seite x von n", echte Bar).
    func updateImportProgress(_ fraction: Float, status: String) {
        importLoadingWindow?.setProgress(CGFloat(fraction), status: status)
    }

    private func noteImportSpinnerStopped() {
        importLoadingWork?.cancel()
        importLoadingWork = nil
        if let win = importLoadingWindow {
            importLoadingWindow = nil
            win.dismissView()
        }
    }

    @objc private func importTapped() {
        guard !importInFlight, let url = shareURL else { return }
        HomePencilHaptics.confirmImpact(in: importButton)
        let current = selectedImportOption === currentDocButton
        let imageMode = current && insertAsImageButton.isSelectedMode
        let pickMode = selectedImportOption === pickDocButton
        let position: PageInsertPosition
        switch insertPositionChoice {
        case 0: position = .beforeCurrent
        case 1: position = .afterCurrent
        case 2: position = .lastPage
        default: position = .afterCurrent
        }
        importInFlight = true
        importCancelled = false
        // V218 (#3): „Während dem importieren kann man andere Sachen machen" — die
        // gesamte Fensterfläche ist bis zum Ende gesperrt (nur das Lade-Fenster bleibt).
        // V221 (#5): die Sperre IST die Abdunklung — sichtbar VOR dem Fenster.
        importBlockerView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        importBlockerView.isHidden = false
        importBlockerView.frame = bounds
        if importBlockerView.superview !== self {
            addSubview(importBlockerView)
        }
        bringSubviewToFront(importBlockerView)
        // V221 (#5): Spinner + Abdunklung VOR das Fenster, das große Lade-Fenster
        // darüber (Escape-Kreuz bleibt bedienbar).
        bringSubviewToFront(activitySpinner)
        if let w = importLoadingWindow { bringSubviewToFront(w) }
        importButton.isEnabled = false
        importButton.alpha = 0.55
        // „am besten den Apple Lade Spin Icon selbst anzeigt" — der große Apple-Spinner
        // läuft mittig über dem Fenster, bis die Ausführung fertig ist.
        activitySpinner.startAnimating()
        // V238 (#9): (Entfernt: `panelClip.bringSubviewToFront(activitySpinner)`
        // war ein No-Op — der Spinner hängt auf self-Ebene und wird oben
        // geordnet; die Lade-Box kommt in `noteImportSpinnerStarted` zuletzt.)
        noteImportSpinnerStarted(title: "Wird importiert…")
        onImportRequest?(url, pickMode ? selectedDocID : nil, imageMode, position)
    }

    /// Vom Host nach abgeschlossenem Import — bei Erfolg schließt sich das Fenster weich.
    func finishImport(success: Bool) {
        importInFlight = false
        importBlockerView.isHidden = true
        importButton.isEnabled = true
        importButton.alpha = 1
        activitySpinner.stopAnimating()
        noteImportSpinnerStopped()
        if success {
            onDismiss?()
        } else {
            setNeedsLayout()
        }
    }

    private func updateImportSelectionChrome() {
        let anySelected = currentDocButton.isSelectedMode || pickDocButton.isSelectedMode
        selectionDivider.backgroundColor = anySelected ? AppTheme.penSelection : AppTheme.border
        step3Divider.backgroundColor = (insertPositionChoice != nil)
            ? AppTheme.penSelection : AppTheme.border
    }

    // V204 (#8c): Share-Inhalt analysieren (PDF? mehrere Bilder? Sonderformate? Ordner
    // mit Bildern?) — währenddessen läuft der Apple-Spinner mittig. Erkennung = Schritt 1
    // sichtbar, Nicht-Erkennung = Fehlerkarte.
    func beginShareAnalysis(shareURL: URL?) {
        guard !shareAnalysisDone else { return }
        shareAnalysisDone = true
        self.shareURL = shareURL
        // V243 (#4a): .goodnotes = Seiten-Import (kein „Als Bild einfügen").
        self.shareIsGoodNotes = shareURL?.pathExtension.lowercased() == "goodnotes"
        guard let shareURL else {
            showFailureCard()
            return
        }
        stepBadge.isHidden = true
        questionLabel.isHidden = true
        selectionDivider.isHidden = true
        currentDocButton.isHidden = true
        pickDocButton.isHidden = true
        activitySpinner.startAnimating()
        noteImportSpinnerStarted(title: "Inhalt wird analysiert…")
        setNeedsLayout()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let itemCount = Self.analyzeSharedContent(at: shareURL)
            DispatchQueue.main.async {
                guard let self else { return }
                self.activitySpinner.stopAnimating()
                self.noteImportSpinnerStopped()
                if let itemCount {
                    self.hasMultipleShareItems = itemCount > 1
                    // V213 (#3b): Baum-Zeilen SOFORT vorbereiten — spätere Taps ändern
                    // nichts an der Struktur und müssen nichts mehr aufbauen.
                    self.buildDocTreeIfNeeded()
                    self.rebuildTreeRows()
                    // V214 (#2): „Dokumente Baum sind schon sichtbar" — der Baum
                    // erscheint erst nach Typ-Auswahl „Dokument auswählen".
                    for row in self.docTreeRows { row.isHidden = true }
                    self.stepBadge.isHidden = false
                    self.questionLabel.isHidden = false
                    self.selectionDivider.isHidden = false
                    self.currentDocButton.isHidden = false
                    self.pickDocButton.isHidden = false
                    self.setNeedsLayout()
                } else {
                    self.showFailureCard()
                }
            }
        }
    }

    /// Erkennt PDFs (auch mehrseitige), einzelne/mehrere Bilder und Ordner mit Bildern.
    /// V208 (#7d): liefert die ANZAHL der Seiten/Bilder (nil = nicht erkannt) — „Als Bild
    /// einfügen" wird bei mehreren Seiten/Bildern abgedunkelt transparent.
    private static func analyzeSharedContent(at url: URL) -> Int? {
        let fm = FileManager.default
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        if isDir.boolValue {
            let imgs = (try? fm.contentsOfDirectory(atPath: url.path))?.filter {
                ["png", "jpg", "jpeg", "heic", "webp", "tiff", "gif"].contains(
                    ($0 as NSString).pathExtension.lowercased())
            } ?? []
            return imgs.isEmpty ? nil : imgs.count
        }
        let ext = url.pathExtension.lowercased()
        // V242 (#4/#6): Original-.goodnotes-Archive (Schema 35) sind eigene
        // Deflate-ZIPs — kein „Diese Datei kann nicht importiert werden" mehr.
        if ext == "goodnotes" {
            guard let data = try? Data(contentsOf: url), !data.isEmpty,
                  let pageCount = GoodNotesArchiveImporter.pageCount(in: data) else { return nil }
            return pageCount
        }
        if ext == "pdf" {
            guard let doc = CGPDFDocument(url as CFURL) else { return nil }
            return max(1, doc.numberOfPages)
        }
        // V224 (#4): „Share-Sheet-Import wird abgelehnt (ungültige Datei)" — ROOT CAUSE:
        // der Analyzer kannte NUR PDF/Bilder; `.godnotesadvanced` kam nie weiter zum
        // (bereits existierenden) Decoder. Jetzt exakt wie PDF: dekodieren, Seitenzahl
        // liefern; defekte Datei = weiterhin „Diese Datei kann nicht importiert werden".
        if ext == GodNotesAdvancedFile.fileExtension {
            guard let data = try? Data(contentsOf: url), !data.isEmpty,
                  let file = try? GodNotesAdvancedFile.decode(from: data) else { return nil }
            return max(1, file.pages.count)
        }
        let imgExts = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "gif", "bmp"]
        if imgExts.contains(ext) {
            return CGImageSourceCreateWithURL(url as CFURL, nil) != nil ? 1 : nil
        }
        return nil
    }

    private func showFailureCard() {
        // V205 (#9): Fehler-Body wie „In Text umwandeln" — Schritt-Inhalt weg, Status +
        // Okay zentriert im Panel.
        stepBadge.isHidden = true
        questionLabel.isHidden = true
        selectionDivider.isHidden = true
        currentDocButton.isHidden = true
        pickDocButton.isHidden = true
        activitySpinner.stopAnimating()
        failureStatusLabel.isHidden = false
        okayButton.isHidden = false
        setNeedsLayout()
        failureStatusLabel.alpha = 0
        okayButton.alpha = 0
        UIView.animate(withDuration: 0.22) {
            self.failureStatusLabel.alpha = 1
            self.okayButton.alpha = 1
        }
    }

    @objc private func okayTapped() {
        HomePencilHaptics.tap(in: okayButton)
        onDismiss?()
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

        // V204 (#8b): grüne "1" links, daneben die Frage "Welcher Importort?".
        // V206 (#8c): Frage + Optionen ein Stück HOCH („viel zu viel Abstand").
        let sidePad: CGFloat = 26
        let badgeY = headerH + 18
        stepBadge.frame = CGRect(x: sidePad, y: badgeY, width: 28, height: 28)
        stepBadgeLabel.frame = stepBadge.bounds
        questionLabel.frame = CGRect(x: sidePad + 28 + 12, y: badgeY - 3,
                                     width: max(60, side - sidePad * 2 - 40), height: 34)

        // V204 (#8c): Spinner mittig im Panel — V221 (#5): self-Ebene, Koordinaten
        // des Panel-Clips konvertieren (Spinner liegt VOR dem Fenster).
        activitySpinner.center = convert(CGPoint(x: panelClip.bounds.midX, y: panelClip.bounds.midY),
                                         from: panelClip)

        // V205 (#9a/#12): zwei Typ-Auswahl-Karten nebeneinander (Design wie
        // EraserModeChoice), Auswahl löst weiterhin nichts aus (nur Schritt 1).
        let optY = badgeY + 28 + 18
        let optH: CGFloat = 122
        let optW = (side - sidePad * 2 - 14) * 0.5
        currentDocButton.setRestingFrame(CGRect(x: sidePad, y: optY, width: optW, height: optH))
        pickDocButton.setRestingFrame(CGRect(x: sidePad + optW + 14, y: optY,
                                             width: optW, height: optH))
        // V206 (#8a): die Trennlinie UNTER den Optionen ist EXAKT wie die unter dem Titel —
        // dünn (1 px) und bis an den Rand (kein Innenabstand).
        selectionDivider.frame = CGRect(x: 0, y: optY + optH + 26, width: side,
                                        height: 1.0 / max(1, traitCollection.displayScale))
        headerDivider.frame = CGRect(x: 0, y: headerH, width: side,
                                     height: 1.0 / max(1, traitCollection.displayScale))

        // V208 (#7): Schritt 2 direkt unter der Trennlinie — „2" + Folgefrage + Inhalt.
        let divY = optY + optH + 26
        let s2Y = divY + 18
        step2Badge.frame = CGRect(x: sidePad, y: s2Y, width: 28, height: 28)
        step2BadgeLabel.frame = step2Badge.bounds
        step2QuestionLabel.frame = CGRect(x: sidePad + 28 + 12, y: s2Y - 3,
                                          width: max(60, side - sidePad * 2 - 40), height: 34)
        let s2ContentY = s2Y + 28 + 14
        if !insertAsPageButton.isHidden {
            // V211 (#3b): „Die Typen aus Schritt 2 müssen EXAKT so groß sein wie die
            // Typen aus Schritt 1" — optH2 = optH = 122.
            let optH2: CGFloat = 122
            // V243 (#4a): Bei .goodnotes gibt es nur „Als neue Seite" — die
            // Karte nutzt die VOLLE Breite (kein leeres halbes Kästchen mit
            // Lücke daneben, wo „Als Bild einfügen" saß).
            let optW2 = insertAsImageButton.isHidden
                ? (side - sidePad * 2)
                : (side - sidePad * 2 - 14) * 0.5
            insertAsPageButton.setRestingFrame(CGRect(x: sidePad, y: s2ContentY,
                                                      width: optW2, height: optH2))
            insertAsImageButton.setRestingFrame(CGRect(x: sidePad + optW2 + 14, y: s2ContentY,
                                                       width: optW2, height: optH2))
        }
        // V209 (#6b/#6d): Fenster-Inhaltsscroll über die GESAMTE Fläche; Zeilen mit
        // Randabstand EXAKT wie im Bewegen-Fenster (x 12, w-24, y 8, +2 pt Lücke).
        docTreeScroll.frame = CGRect(x: 0, y: 0, width: side, height: side)
        docTreeContentStartY = s2ContentY
        var ry: CGFloat = s2ContentY + 8
        if docTreeRows.contains(where: { !$0.isHidden }) {
            ry = layoutDocTreeRows(collapsed: [])
        }
        var contentBottom: CGFloat = divY + 2
        if !insertAsPageButton.isHidden {
            contentBottom = max(contentBottom, s2ContentY + 122 + 12)
        }
        if !docTreeRows.contains(where: { !$0.isHidden }) {
            contentBottom = max(contentBottom, s2Y + 28 + 14)
        } else {
            contentBottom = max(contentBottom, ry + 10)
        }
        // V211 (#3e): Schritt 3 „Welche Seite?" — Trennlinie + „3" + Frage + 3 Karten
        // (Vor/Nach aktueller Seite wie in der Seitenleiste, Letzte Seite = Import-Icon).
        if step3Visible {
            let s3Top = contentBottom + 20
            let hair = 1.0 / max(1, traitCollection.displayScale)
            step3Divider.frame = CGRect(x: 0, y: s3Top - 12, width: side, height: hair)
            step3Badge.frame = CGRect(x: sidePad, y: s3Top, width: 28, height: 28)
            step3BadgeLabel.frame = step3Badge.bounds
            step3QuestionLabel.frame = CGRect(x: sidePad + 28 + 12, y: s3Top - 3,
                                              width: max(60, side - sidePad * 2 - 40), height: 34)
            let s3ContentY = s3Top + 28 + 14
            let optW3 = (side - sidePad * 2 - 28) / 3
            let optH3: CGFloat = 122
            positionAboveButton.setRestingFrame(CGRect(x: sidePad, y: s3ContentY,
                                                       width: optW3, height: optH3))
            positionBelowButton.setRestingFrame(CGRect(x: sidePad + optW3 + 14, y: s3ContentY,
                                                       width: optW3, height: optH3))
            positionLastButton.setRestingFrame(CGRect(x: sidePad + (optW3 + 14) * 2, y: s3ContentY,
                                                      width: optW3, height: optH3))
            contentBottom = max(contentBottom, s3ContentY + optH3 + 12)
        }
        // V214 (#2): „Import Knopf ohne Trennlinie über sich, etwas höher, unten
        // BLEIBEN — nicht mit ins Scroll-Frame" — IMMER fest unten in panelClip,
        // OHNE Trennlinie, ein Stück höher (y = side - impH - 30). Der Scroll-Inhalt
        // endet über dem Button.
        let impH: CGFloat = 52
        if importButtonShown {
            if importButton.superview !== panelClip {
                panelClip.addSubview(importButton)
            }
            importButton.frame = CGRect(x: sidePad, y: side - impH - 30,
                                        width: side - sidePad * 2, height: impH)
            panelClip.bringSubviewToFront(importButton)
        }
        // V219 (#4): „UNTEN SIND DIE SACHEN JETZT GECLIPT" + „bei welcher Seite
        // scrollt es" — BEIDE V218-Konsequenzen des verkürzten Scroll-Rahmens.
        // Der Rahmen ist jetzt IMMER die volle Fläche (nie geclipt!), der Import-
        // Button liegt darüber und die Content-Insets reservieren seinen Platz:
        // der Rahmen SPRINGT nie mehr (kein sichtbares „Scrollen" bei Taps).
        docTreeScroll.frame = CGRect(x: 0, y: 0, width: side, height: max(120, side))
        let bottomReserve: CGFloat = importButtonShown ? (impH + 36) : 16
        docTreeScroll.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: bottomReserve, right: 0)
        docTreeScroll.contentSize = CGSize(width: side, height: contentBottom + 16)
        // Offset nur bei WIRKLICHEM Überlauf sanft begrenzen (kein harter Sprung).
        let visibleH = max(120, side)
        let maxOffsetY = max(0, contentBottom + 16 + bottomReserve - visibleH)
        if docTreeScroll.contentOffset.y > maxOffsetY + 1 {
            UIView.animate(withDuration: 0.2, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.docTreeScroll.contentOffset = CGPoint(x: 0, y: maxOffsetY)
            }
        }
        // Opake Kopf-Maske: gescrollte Inhalte laufen sauber UNTER dem Titel durch.
        headerMaskView.frame = CGRect(x: 0, y: 0, width: side, height: headerH)
        panelClip.bringSubviewToFront(headerMaskView)
        panelClip.bringSubviewToFront(titleLabel)
        panelClip.bringSubviewToFront(closeButton)
        panelClip.bringSubviewToFront(headerDivider)
        // V221 (#5): Spinner liegt auf self-Ebene VOR dem Fenster.
        bringSubviewToFront(activitySpinner)
        panelClip.bringSubviewToFront(failureStatusLabel)
        panelClip.bringSubviewToFront(okayButton)

        // V205 (#9c): Fehler-Body EXAKT wie „In Text umwandeln" (layoutStatusPhase):
        // Label-Höhe dynamisch, 22 pt Abstand, Okay min(180)×44 mittig, pad 28.
        let bodyH = max(120, side - headerH)
        let padF: CGFloat = 28
        let labelWF = max(120, side - padF * 2)
        let labelHF = ceil(failureStatusLabel.sizeThatFits(
            CGSize(width: labelWF, height: bodyH * 0.6)).height)
        let btnWF: CGFloat = min(180, labelWF)
        let btnHF: CGFloat = 44
        let totalHF = labelHF + 22 + btnHF
        let topYF = headerH + (bodyH - totalHF) * 0.5
        failureStatusLabel.frame = CGRect(x: padF, y: topYF, width: labelWF, height: labelHF)
        okayButton.setRestingFrame(CGRect(x: (side - btnWF) * 0.5, y: topYF + labelHF + 22,
                                          width: btnWF, height: btnHF))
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

// MARK: - V203 (#9): Import wizard building blocks

/// Type chip exactly like the eraser type selection (`EraserModeChoice`):
/// placeholder glyph above, caption below, green fill surface when selected.
private final class ImportTypeChoiceButton: AccessoryButton {
    private let glyph = UIImageView()
    private let caption = UILabel()
    private let symbolName: String
    private var isChosen = false

    init(title: String, symbolName: String) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        restingColor = AppTheme.modeRest
        selectedSurfaceColor = AppTheme.penSelection
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        glyph.image = UIImage(systemName: symbolName, withConfiguration: cfg)?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
        caption.font = AppTheme.futuraDemi(14)
        caption.textAlignment = .center
        caption.text = title
        [glyph, caption].forEach { addSubview($0) }
        setSelected(false)
        accessibilityLabel = title
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:symbolName:)") }

    func setSelected(_ selected: Bool) {
        isChosen = selected
        isSelectedMode = selected
        caption.textColor = selected ? .white : AppTheme.ink
        let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        glyph.image = UIImage(systemName: symbolName, withConfiguration: cfg)?
            .withTintColor(selected ? .white : AppTheme.penSelection, renderingMode: .alwaysOriginal)
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: (bounds.width - 52) / 2, y: 12, width: 52, height: 52)
        caption.frame = CGRect(x: 4, y: bounds.height - 30, width: bounds.width - 8, height: 24)
    }
}

/// Source option row with a placeholder icon — looks selectable, the tap intentionally
/// triggers nothing yet (V203 (#9) is step 1 only).
/// V205 (#9/#12): Typ-Auswahl-Karte im Design von `EraserModeChoice` (großes Icon oben,
/// Name darunter) auf `AccessoryButton`-Basis — damit sind Hover/Press endlich RICHTIG
/// animiert (die alte UIControl-Version hatte hässliches hartes Umfärben). Icons aus
/// BlattwerkIcons B06 („Dokument importieren" / „in anderem Dokument importieren").
private final class ImportSourceOptionRow: AccessoryButton {
    private let glyph = UIImageView()
    private let caption = UILabel()

    init(title: String, assetName: String) {
        super.init(frame: .zero)
        restingColor = AppTheme.modeRest
        selectedSurfaceColor = AppTheme.penSelection
        animatePressScale = true
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        // V207 (#8d): `compatibleWith: nil` — mit traitCollection zur Init-Zeit blieb der
        // Icon-Lookup leer (wie beim Such-Icon).
        glyph.image = UIImage(named: assetName, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        caption.font = AppTheme.futuraDemi(14.5)
        caption.textAlignment = .center
        caption.textColor = AppTheme.ink
        caption.text = title
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.8
        [glyph, caption].forEach { addSubview($0) }
        accessibilityLabel = title
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:assetName:)") }

    /// V209 (#6a): „ausgewählte Typen haben IMMER NOCH keinen WEISSEN Text" — die Caption
    /// blieb bei grüner Auswahl-Fläche dunkel. Bei Auswahl jetzt WEISS wie überall sonst.
    override var isSelectedMode: Bool {
        didSet { caption.textColor = isSelectedMode ? .white : AppTheme.ink }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let glyphSide: CGFloat = min(62, max(40, bounds.height - 46))
        glyph.frame = CGRect(x: (bounds.width - glyphSide) * 0.5, y: 12,
                             width: glyphSide, height: glyphSide)
        caption.frame = CGRect(x: 8, y: bounds.height - 32,
                               width: bounds.width - 16, height: 26)
    }
}
