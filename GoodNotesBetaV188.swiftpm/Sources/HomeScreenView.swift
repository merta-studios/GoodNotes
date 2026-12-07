import UIKit

// MARK: - V185–V188 (#3, #13–#16): Home Screen ("GoodNotes Advanced") + Persistent Folder System

/// Filter options presented in the Home Screen filter bubble popover (UI-only in V188;
/// always resets back to `.all` when returning to Home).
enum HomeDocumentFilter: String, CaseIterable {
    case all = "Alle"
    case favorites = "Favoriten"
    case documents = "Dokumente"
    case folders = "Ordner"
}

/// Start screen shown at app launch and when returning from the Editor.
/// Keeps the Editor and all open tabs resident in memory while Home is visible.
/// V188: Persists folders only (`HomeFolderStore`); no notebook/document creation or persistence yet.
final class HomeScreenView: UIView, UIScrollViewDelegate, UIDropInteractionDelegate {
    var onOpenEditor: ((UIView) -> Void)?
    var onTapSettings: (() -> Void)?
    weak var hostViewController: UIViewController?

    /// Exposed so the host VC can zoom the Editor directly out of this button's frame.
    let openButton = UIButton(type: .custom)

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    /// V188 (#2 & #3): Taller, pure neutral monochrome top header band (zero rainbow/blue glow!).
    private let headerExtensionView = UIView()
    private let headerBandView = UIView()
    private let headerBackdropGradient = CAGradientLayer()
    private let headerDivider = UIView()

    /// V188 (#2): Pure transparent monochrome Liquid Glass uniform-stroke "Hello" script title.
    private let titleHost = HomeLiquidGlassTitleView()
    private let subtitleLabel = UILabel()

    /// V188 (#3): Toolbar moved DOWN into the lower gray document area.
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

    /// V188 (#14): Folder stage below the "Dokumente" toolbar (slides right-to-left on open).
    private let folderClipView = UIView()
    private let folderStageView = UIView()
    private let subfolderHeaderView = UIView()
    private let backButtonContainer = UIView()
    private var backGlassView: UIVisualEffectView?
    private let backButton = UIButton(type: .custom)
    private let subfolderTitleLabel = UILabel()
    private let emptyStateLabel = UILabel()
    private var folderCells: [HomeFolderCellView] = []
    private var isBackDropActive = false

    private var currentFolderID: UUID? = nil
    private var selectedFilter: HomeDocumentFilter = .all
    private var selectedSort: HomeDocumentSort = HomeDocumentSort.persisted

    private weak var activeFilterPopover: HomeFilterPopoverOverlay?
    private weak var activeNewPopover: HomeNewItemPopoverOverlay?
    private weak var activeFolderMenu: HomeFolderActionMenuOverlay?
    private weak var activeFolderMenuAnchor: UIView?
    private weak var activeFolderModal: HomeFolderEditorModalOverlay?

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

        headerExtensionView.isUserInteractionEnabled = false
        contentView.addSubview(headerExtensionView)

        headerBandView.clipsToBounds = true
        contentView.addSubview(headerBandView)

        headerBackdropGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        headerBackdropGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        headerBandView.layer.addSublayer(headerBackdropGradient)

        headerBandView.addSubview(titleHost)

        subtitleLabel.text = "Alles kostenlos. Erweiterte Funktionen."
        subtitleLabel.font = AppTheme.futuraMedium(14.5)
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 1
        subtitleLabel.adjustsFontSizeToFitWidth = true
        subtitleLabel.minimumScaleFactor = 0.80
        subtitleLabel.isUserInteractionEnabled = false
        headerBandView.addSubview(subtitleLabel)

        headerDivider.isUserInteractionEnabled = false
        contentView.addSubview(headerDivider)

        // V188 (#3): "Dokumente", Filter, "Neu", and "Einstellungen" now live inside the lower gray area!
        documentsHeadingLabel.text = "Dokumente"
        documentsHeadingLabel.font = UIFont(name: "Futura-Bold", size: 32) ?? AppTheme.futuraDemi(32)
        documentsHeadingLabel.textAlignment = .left
        documentsHeadingLabel.numberOfLines = 1
        documentsHeadingLabel.adjustsFontSizeToFitWidth = true
        documentsHeadingLabel.minimumScaleFactor = 0.72
        documentsHeadingLabel.isUserInteractionEnabled = true
        documentsHeadingLabel.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(documentsHeadingTapped))
        )
        contentView.addSubview(documentsHeadingLabel)

        configureFilterButton()
        configureCombinedActionButtons()
        configureFolderStage()
        configureOpenButton()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyThemeColors()
        }
        applyThemeColors()
        rebuildFolderCells()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private static func makeGlassEffect() -> UIVisualEffect {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect()
            effect.isInteractive = true
            return effect
        }
        #endif
        return UIBlurEffect(style: .systemChromeMaterial)
    }

    private func configureFilterButton() {
        filterPillContainer.backgroundColor = .clear
        filterPillContainer.layer.cornerRadius = 22
        filterPillContainer.layer.cornerCurve = .continuous
        filterPillContainer.clipsToBounds = false
        filterPillContainer.layer.shadowColor = UIColor.black.cgColor
        filterPillContainer.layer.shadowRadius = 14
        filterPillContainer.layer.shadowOffset = CGSize(width: 0, height: 5)
        contentView.addSubview(filterPillContainer)

        let blur = UIVisualEffectView(effect: Self.makeGlassEffect())
        blur.layer.cornerRadius = 22
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        filterPillContainer.addSubview(blur)
        filterGlassView = blur

        filterButton.accessibilityLabel = "Filter: Alle"
        filterButton.addTarget(self, action: #selector(filterTapped), for: .touchUpInside)
        blur.contentView.addSubview(filterButton)
    }

    private func configureCombinedActionButtons() {
        actionsPillContainer.backgroundColor = .clear
        actionsPillContainer.layer.cornerRadius = 22
        actionsPillContainer.layer.cornerCurve = .continuous
        actionsPillContainer.clipsToBounds = false
        actionsPillContainer.layer.shadowColor = UIColor.black.cgColor
        actionsPillContainer.layer.shadowRadius = 14
        actionsPillContainer.layer.shadowOffset = CGSize(width: 0, height: 5)
        contentView.addSubview(actionsPillContainer)

        let blur = UIVisualEffectView(effect: Self.makeGlassEffect())
        blur.layer.cornerRadius = 22
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        actionsPillContainer.addSubview(blur)
        actionsGlassView = blur

        newButton.accessibilityLabel = "Neu"
        newButton.addTarget(self, action: #selector(newTapped), for: .touchUpInside)
        blur.contentView.addSubview(newButton)

        actionsDivider.isUserInteractionEnabled = false
        blur.contentView.addSubview(actionsDivider)

        settingsButton.accessibilityLabel = "Einstellungen"
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        blur.contentView.addSubview(settingsButton)
    }

    private func configureFolderStage() {
        folderClipView.backgroundColor = .clear
        folderClipView.clipsToBounds = true
        contentView.addSubview(folderClipView)

        folderStageView.backgroundColor = .clear
        folderClipView.addSubview(folderStageView)

        subfolderHeaderView.backgroundColor = .clear
        subfolderHeaderView.isHidden = true
        folderStageView.addSubview(subfolderHeaderView)

        backButtonContainer.backgroundColor = .clear
        backButtonContainer.layer.cornerRadius = 20
        backButtonContainer.layer.cornerCurve = .continuous
        backButtonContainer.layer.shadowColor = UIColor.black.cgColor
        backButtonContainer.layer.shadowRadius = 10
        backButtonContainer.layer.shadowOffset = CGSize(width: 0, height: 4)
        backButtonContainer.addInteraction(UIDropInteraction(delegate: self))
        subfolderHeaderView.addSubview(backButtonContainer)

        let backBlur = UIVisualEffectView(effect: Self.makeGlassEffect())
        backBlur.layer.cornerRadius = 20
        backBlur.layer.cornerCurve = .continuous
        backBlur.clipsToBounds = true
        backButtonContainer.addSubview(backBlur)
        backGlassView = backBlur

        let chevCfg = UIImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
        backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: chevCfg), for: .normal)
        backButton.accessibilityLabel = "Zurück"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backBlur.contentView.addSubview(backButton)

        subfolderTitleLabel.font = UIFont(name: "Futura-Bold", size: 24) ?? AppTheme.futuraDemi(24)
        subfolderTitleLabel.textAlignment = .left
        subfolderTitleLabel.numberOfLines = 1
        subfolderTitleLabel.lineBreakMode = .byTruncatingTail
        subfolderTitleLabel.isUserInteractionEnabled = false
        subfolderHeaderView.addSubview(subfolderTitleLabel)

        emptyStateLabel.text = "Keine Inhalte."
        emptyStateLabel.font = AppTheme.futuraMedium(17.0)
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.isUserInteractionEnabled = false
        emptyStateLabel.isHidden = true
        folderStageView.addSubview(emptyStateLabel)
    }

    /// V188 (#15): Keep the temporary "Öffnen" button placed tidily (floating bottom-right pill
    /// so it stays effortlessly reachable without obstructing folders or "Keine Inhalte.").
    private func configureOpenButton() {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var cfg = UIButton.Configuration.prominentGlass()
            cfg.title = "Öffnen"
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = AppTheme.penSelection
            cfg.baseForegroundColor = .white
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = AppTheme.futuraDemi(15.5)
                return out
            }
            openButton.configuration = cfg
        } else {
            configureLegacyOpenButton()
        }
        #else
        configureLegacyOpenButton()
        #endif
        openButton.layer.cornerCurve = .continuous
        openButton.layer.shadowColor = UIColor.black.cgColor
        openButton.layer.shadowOpacity = 0.18
        openButton.layer.shadowRadius = 16
        openButton.layer.shadowOffset = CGSize(width: 0, height: 7)
        openButton.accessibilityLabel = "Betadokument öffnen"
        openButton.isPointerInteractionEnabled = true
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)
        addSubview(openButton)
    }

    private func configureLegacyOpenButton() {
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Öffnen"
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = AppTheme.penSelection
        cfg.baseForegroundColor = .white
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(15.5)
            return out
        }
        openButton.configuration = cfg
    }

    private func applyThemeColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        // V188 (#2): Pure neutral monochrome light/dark surfaces — ZERO green/blue/rainbow tint!
        let bodyBg = dark
            ? UIColor(white: 0.055, alpha: 1.0)
            : UIColor(white: 0.935, alpha: 1.0)
        let headerBg = dark
            ? UIColor(white: 0.118, alpha: 1.0)
            : UIColor(white: 0.988, alpha: 1.0)

        backgroundColor = bodyBg
        headerExtensionView.backgroundColor = headerBg
        headerBandView.backgroundColor = headerBg

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if dark {
            headerBackdropGradient.colors = [
                UIColor(white: 0.135, alpha: 1.0).cgColor,
                UIColor(white: 0.108, alpha: 1.0).cgColor,
            ]
        } else {
            headerBackdropGradient.colors = [
                UIColor(white: 0.996, alpha: 1.0).cgColor,
                UIColor(white: 0.968, alpha: 1.0).cgColor,
            ]
        }
        CATransaction.commit()

        headerDivider.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.08)

        subtitleLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.62)
            : UIColor(white: 0.28, alpha: 0.68)
        documentsHeadingLabel.textColor = dark ? .white : UIColor(white: 0.10, alpha: 1)
        subfolderTitleLabel.textColor = dark ? .white : UIColor(white: 0.12, alpha: 1)
        backButton.tintColor = dark ? .white : UIColor(white: 0.14, alpha: 1)
        emptyStateLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.42)
            : UIColor.black.withAlphaComponent(0.38)

        actionsDivider.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.18)
            : UIColor.black.withAlphaComponent(0.12)

        let borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.20)
            : UIColor.black.withAlphaComponent(0.09)).cgColor
        for blur in [filterGlassView, actionsGlassView, backGlassView].compactMap({ $0 }) {
            blur.layer.borderWidth = 0.75
            blur.layer.borderColor = borderColor
        }
        let shadowOpacity: Float = dark ? 0.34 : 0.10
        filterPillContainer.layer.shadowOpacity = shadowOpacity
        actionsPillContainer.layer.shadowOpacity = shadowOpacity
        backButtonContainer.layer.shadowOpacity = shadowOpacity

        filterButton.refreshAppearance(dark: dark)
        newButton.refreshAppearance(dark: dark)
        settingsButton.refreshAppearance(dark: dark)
        for cell in folderCells { cell.refreshTheme() }
        titleHost.updateTheme(isDark: dark)
    }

    // MARK: - Folder Grid Management & Animated Navigation (V188 #14)

    private enum NavigationDirection {
        case none
        case push    // right-to-left (opening a folder)
        case pop     // left-to-right (going back to parent / root)
    }

    private func navigateToFolder(_ targetID: UUID?, direction: NavigationDirection) {
        dismissPopovers(animated: false)
        // Guard against stale deleted folder IDs.
        let resolvedID: UUID? = targetID.flatMap { HomeFolderStore.shared.folder(withID: $0)?.id }
        let stageW = max(folderClipView.bounds.width, bounds.width)

        if direction == .none || stageW < 10 {
            currentFolderID = resolvedID
            rebuildFolderCells()
            setNeedsLayout()
            layoutIfNeeded()
            return
        }

        let outgoingSnapshot = folderStageView.snapshotView(afterScreenUpdates: false)
        outgoingSnapshot?.frame = folderStageView.frame
        if let outgoingSnapshot {
            folderClipView.addSubview(outgoingSnapshot)
        }

        currentFolderID = resolvedID
        rebuildFolderCells()
        setNeedsLayout()
        layoutIfNeeded()

        let shift: CGFloat = (direction == .push) ? stageW : -stageW
        folderStageView.transform = CGAffineTransform(translationX: shift, y: 0)
        folderStageView.alpha = 0.35

        UIView.animate(withDuration: 0.34, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.16,
                       options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
            self.folderStageView.transform = .identity
            self.folderStageView.alpha = 1.0
            outgoingSnapshot?.transform = CGAffineTransform(translationX: -shift * 0.45, y: 0)
            outgoingSnapshot?.alpha = 0.0
        } completion: { _ in
            outgoingSnapshot?.removeFromSuperview()
        }
    }

    private func rebuildFolderCells(animated: Bool = false) {
        // Validate current folder still exists.
        if let cid = currentFolderID, HomeFolderStore.shared.folder(withID: cid) == nil {
            currentFolderID = nil
        }

        if let cid = currentFolderID, let current = HomeFolderStore.shared.folder(withID: cid) {
            subfolderHeaderView.isHidden = false
            subfolderTitleLabel.text = current.name
        } else {
            subfolderHeaderView.isHidden = true
            subfolderTitleLabel.text = nil
        }

        for cell in folderCells { cell.removeFromSuperview() }
        folderCells.removeAll()

        let items = HomeFolderStore.shared.folders(in: currentFolderID, sortedBy: selectedSort)
        emptyStateLabel.isHidden = !items.isEmpty

        for item in items {
            let cell = HomeFolderCellView(folder: item)
            cell.onOpen = { [weak self] opened in
                self?.navigateToFolder(opened.id, direction: .push)
            }
            cell.onTapChevron = { [weak self] folder, anchorView in
                self?.presentFolderActionMenu(for: folder, anchorView: anchorView)
            }
            cell.canAcceptDrop = { draggedID, targetID in
                HomeFolderStore.shared.canMoveFolder(id: draggedID, into: targetID)
            }
            cell.onDropFolder = { [weak self] draggedID, targetID in
                guard let self else { return }
                if HomeFolderStore.shared.moveFolder(id: draggedID, into: targetID) {
                    self.rebuildFolderCells(animated: true)
                }
            }
            folderStageView.addSubview(cell)
            folderCells.append(cell)
        }

        setNeedsLayout()
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.15,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
    }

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
                modal?.dismissAnimated { [weak self] in
                    // V188 (#13): Saving a new folder creates and immediately opens it!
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
                    self?.rebuildFolderCells(animated: true)
                }
            }
        }
        addSubview(modal)
        activeFolderModal = modal
        modal.presentAnimated()
    }

    private func presentFolderActionMenu(for folder: HomeFolderItem, anchorView: UIView) {
        dismissPopovers(animated: false)
        let anchor = anchorView.convert(anchorView.bounds, to: self)
        let hasKids = HomeFolderStore.shared.childCount(of: folder.id) > 0
        let menu = HomeFolderActionMenuOverlay(
            frame: bounds,
            anchorRect: anchor,
            folder: folder,
            hasChildren: hasKids
        )
        menu.onRename = { [weak self] newName in
            HomeFolderStore.shared.renameFolder(id: folder.id, to: newName)
            self?.rebuildFolderCells(animated: true)
        }
        menu.onCustomize = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated(commitPendingRename: false)
            if let fresh = HomeFolderStore.shared.folder(withID: folder.id) {
                self.presentFolderEditor(mode: .edit(fresh))
            }
        }
        menu.onUnpackContents = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated(commitPendingRename: false)
            let moved = HomeFolderStore.shared.unpackFolderContents(id: folder.id)
            if moved > 0 {
                self.rebuildFolderCells(animated: true)
            }
        }
        menu.onDelete = { [weak self, weak menu] in
            guard let self else { return }
            if self.activeFolderMenu === menu {
                self.activeFolderMenu = nil
                self.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated(commitPendingRename: false)
            self.confirmDeleteFolder(folder)
        }
        menu.onDismiss = { [weak self, weak menu] in
            if self?.activeFolderMenu === menu {
                self?.activeFolderMenu = nil
                self?.activeFolderMenuAnchor = nil
            }
            menu?.dismissAnimated(commitPendingRename: true)
        }
        addSubview(menu)
        activeFolderMenu = menu
        activeFolderMenuAnchor = anchorView
        menu.presentAnimated()
    }

    private func confirmDeleteFolder(_ folder: HomeFolderItem) {
        let fresh = HomeFolderStore.shared.folder(withID: folder.id) ?? folder
        let descendants = HomeFolderStore.shared.totalDescendantCount(of: fresh.id)
        let message: String
        if descendants > 0 {
            message = "„\(fresh.name)“ und \(descendants) enthaltene\(descendants == 1 ? "r Unterordner" : " Unterordner") werden dauerhaft entfernt."
        } else {
            message = "„\(fresh.name)“ wird dauerhaft entfernt."
        }
        let alert = UIAlertController(
            title: "In den Papierkorb?",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "In den Papierkorb", style: .destructive) { [weak self] _ in
            HomeFolderStore.shared.deleteFolderRecursively(id: fresh.id)
            self?.rebuildFolderCells(animated: true)
        })
        if let vc = hostViewController ?? findNearestViewController() {
            vc.present(alert, animated: true)
        }
    }

    private func findNearestViewController() -> UIViewController? {
        var r: UIResponder? = next
        while let cur = r {
            if let vc = cur as? UIViewController { return vc }
            r = cur.next
        }
        return window?.rootViewController
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }

        scrollView.frame = bounds

        let safeTop = max(safeAreaInsets.top, 20)
        let safeBottom = max(safeAreaInsets.bottom, 16)
        let horizontalPad = max(28, safeAreaInsets.left + 24, safeAreaInsets.right + 24)
        let innerW = max(260, w - horizontalPad * 2)
        let isCompactRow = w < 580

        // V188 (#3): Generous taller upper header band strictly for the monochrome Liquid Glass title + subtitle.
        let minHeaderH: CGFloat = isCompactRow ? (safeTop + 196) : (safeTop + 216)
        let maxHeaderH: CGFloat = min(400, round(h * 0.42))
        let targetHeaderH = round(h * 0.345)
        let headerH = max(minHeaderH, min(maxHeaderH, targetHeaderH))

        headerExtensionView.frame = CGRect(x: 0, y: -600, width: w, height: 600)
        headerBandView.frame = CGRect(x: 0, y: 0, width: w, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: w, height: 1.0 / max(1, traitCollection.displayScale))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        headerBackdropGradient.frame = headerBandView.bounds
        CATransaction.commit()

        // Centered Liquid Glass "GoodNotes Advanced" script + subtitle inside the taller header band.
        let topZoneTop = safeTop + 16
        let topZoneBottom = headerH - 22
        let topZoneH = max(92, topZoneBottom - topZoneTop)
        let subH: CGFloat = 22
        let gapTitleSub: CGFloat = 6
        let titleH = min(132, max(64, topZoneH - subH - gapTitleSub - 8))
        let groupH = titleH + gapTitleSub + subH
        let groupY = round(topZoneTop + max(0, (topZoneH - groupH) * 0.48))

        titleHost.frame = CGRect(x: horizontalPad, y: groupY, width: innerW, height: titleH)
        subtitleLabel.frame = CGRect(x: horizontalPad, y: titleHost.frame.maxY + gapTitleSub, width: innerW, height: subH)

        // V188 (#3): "Dokumente", Filter, "Neu", and "Einstellungen" inside the LOWER GRAY AREA!
        let pillH: CGFloat = 44
        let toolbarTop = headerH + 22
        let newBtnW: CGFloat = 104
        let divW: CGFloat = 1
        let settingsBtnW: CGFloat = 48
        let actionsW = newBtnW + divW + settingsBtnW
        let filterTextW = ceil((selectedFilter.rawValue as NSString).size(
            withAttributes: [.font: AppTheme.futuraDemi(14.5)]
        ).width)
        let filterW = max(118, min(168, 16 + 20 + 8 + filterTextW + 18))

        let headingSize = documentsHeadingLabel.sizeThatFits(CGSize(width: innerW, height: 48))
        let headingH: CGFloat = 42

        let toolbarBottom: CGFloat
        if isCompactRow {
            documentsHeadingLabel.frame = CGRect(x: horizontalPad, y: toolbarTop, width: innerW, height: headingH)
            let rowY = documentsHeadingLabel.frame.maxY + 10
            let clampedFilterW = min(filterW, max(96, innerW - actionsW - 12))
            filterPillContainer.frame = CGRect(x: horizontalPad, y: rowY, width: clampedFilterW, height: pillH)
            actionsPillContainer.frame = CGRect(x: w - horizontalPad - actionsW, y: rowY, width: actionsW, height: pillH)
            toolbarBottom = rowY + pillH
        } else {
            let maxHeadingW = max(120, innerW - filterW - actionsW - 36)
            let headingW = min(ceil(headingSize.width) + 2, maxHeadingW)
            documentsHeadingLabel.frame = CGRect(
                x: horizontalPad,
                y: round(toolbarTop + (pillH - headingH) * 0.5),
                width: headingW,
                height: headingH
            )
            filterPillContainer.frame = CGRect(
                x: round(documentsHeadingLabel.frame.maxX + 18),
                y: toolbarTop,
                width: filterW,
                height: pillH
            )
            actionsPillContainer.frame = CGRect(
                x: round(w - horizontalPad - actionsW),
                y: toolbarTop,
                width: actionsW,
                height: pillH
            )
            toolbarBottom = toolbarTop + pillH
        }

        filterGlassView?.frame = filterPillContainer.bounds
        filterButton.frame = filterPillContainer.bounds
        filterPillContainer.layer.shadowPath = UIBezierPath(
            roundedRect: filterPillContainer.bounds, cornerRadius: 22).cgPath

        actionsGlassView?.frame = actionsPillContainer.bounds
        newButton.frame = CGRect(x: 0, y: 0, width: newBtnW, height: pillH)
        actionsDivider.frame = CGRect(x: newBtnW, y: 10, width: divW, height: pillH - 20)
        settingsButton.frame = CGRect(x: newBtnW + divW, y: 0, width: settingsBtnW, height: pillH)
        actionsPillContainer.layer.shadowPath = UIBezierPath(
            roundedRect: actionsPillContainer.bounds, cornerRadius: 22).cgPath

        // V188 (#14): Folder stage below the toolbar (subfolder header + responsive ~6-col grid).
        let stageTop = toolbarBottom + 16
        var stageY: CGFloat = 0

        if !subfolderHeaderView.isHidden {
            let subBarH: CGFloat = 42
            subfolderHeaderView.frame = CGRect(x: horizontalPad, y: 0, width: innerW, height: subBarH)
            let backSide: CGFloat = 40
            backButtonContainer.frame = CGRect(x: 0, y: round((subBarH - backSide) * 0.5), width: backSide, height: backSide)
            backGlassView?.frame = backButtonContainer.bounds
            backButton.frame = backButtonContainer.bounds
            backButtonContainer.layer.shadowPath = UIBezierPath(
                roundedRect: backButtonContainer.bounds, cornerRadius: 20).cgPath
            subfolderTitleLabel.frame = CGRect(
                x: backButtonContainer.frame.maxX + 14,
                y: 0,
                width: max(40, innerW - backSide - 14),
                height: subBarH
            )
            stageY = subBarH + 14
        }

        // Responsive grid (~6 columns on iPad Air 11" M4 landscape ~1180pt, adapting smoothly).
        let colGap: CGFloat = w < 520 ? 10 : 14
        let rowGap: CGFloat = 14
        let cols = max(2, min(8, Int(floor((innerW + colGap) / 172.0))))
        let cellW = floor((innerW - colGap * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH = round(min(176, max(134, cellW * 0.86 + 34)))

        let minRemainingH = max(220, h - stageTop - safeBottom - 24)
        var gridBottom = stageY

        if folderCells.isEmpty {
            let emptyAreaH = max(180, minRemainingH - stageY - 40)
            emptyStateLabel.frame = CGRect(
                x: horizontalPad,
                y: stageY + round((emptyAreaH - 28) * 0.44),
                width: innerW,
                height: 28
            )
            gridBottom = stageY + emptyAreaH
        } else {
            let totalGridW = cellW * CGFloat(cols) + colGap * CGFloat(cols - 1)
            let gridStartX = horizontalPad + floor((innerW - totalGridW) * 0.5)
            for (index, cell) in folderCells.enumerated() {
                let r = index / cols
                let c = index % cols
                let cx = gridStartX + CGFloat(c) * (cellW + colGap)
                let cy = stageY + CGFloat(r) * (cellH + rowGap)
                cell.frame = CGRect(x: cx, y: cy, width: cellW, height: cellH)
            }
            let rowCount = Int(ceil(Double(folderCells.count) / Double(cols)))
            gridBottom = stageY + CGFloat(rowCount) * cellH + CGFloat(max(0, rowCount - 1)) * rowGap
        }

        let stageH = max(minRemainingH, gridBottom + 104)
        folderClipView.frame = CGRect(x: 0, y: stageTop, width: w, height: stageH)
        if folderStageView.transform.isIdentity {
            folderStageView.frame = folderClipView.bounds
        }

        let contentH = max(h + 1, stageTop + stageH + safeBottom)
        contentView.frame = CGRect(x: 0, y: 0, width: w, height: contentH)
        scrollView.contentSize = CGSize(width: w, height: contentH)

        // V188 (#15): Tidy floating temporary "Öffnen" pill in the bottom-right corner.
        let openW: CGFloat = 132
        let openH: CGFloat = 46
        openButton.frame = CGRect(
            x: round(w - horizontalPad - openW),
            y: round(h - safeBottom - openH - 12),
            width: openW,
            height: openH
        )
        openButton.layer.cornerRadius = openH * 0.5
        openButton.layer.shadowPath = UIBezierPath(
            roundedRect: openButton.bounds, cornerRadius: openH * 0.5).cgPath

        // Keep any open popover/modal anchored cleanly during rotation/resize.
        if let pop = activeFilterPopover {
            pop.frame = bounds
            pop.anchorRect = filterPillContainer.convert(filterPillContainer.bounds, to: self)
            pop.setNeedsLayout()
        }
        if let pop = activeNewPopover {
            pop.frame = bounds
            pop.anchorRect = newButton.convert(newButton.bounds, to: self)
            pop.setNeedsLayout()
        }
        if let menu = activeFolderMenu, let anchorV = activeFolderMenuAnchor {
            menu.frame = bounds
            menu.anchorRect = anchorV.convert(anchorV.bounds, to: self)
            menu.setNeedsLayout()
        }
        if let modal = activeFolderModal {
            modal.frame = bounds
            modal.setNeedsLayout()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dismissPopovers(animated: true)
    }

    // MARK: - UIDropInteractionDelegate (Drop onto Back Button -> Move to Parent Folder)

    private func backDropTargetParentID() -> (valid: Bool, parentID: UUID?) {
        guard let cid = currentFolderID,
              let cur = HomeFolderStore.shared.folder(withID: cid) else {
            return (false, nil)
        }
        return (true, cur.parentID)
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        let info = backDropTargetParentID()
        guard info.valid,
              let draggedID = session.localDragSession?.items.first?.localObject as? UUID else {
            return false
        }
        return HomeFolderStore.shared.canMoveFolder(id: draggedID, into: info.parentID)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
        isBackDropActive = true
        UIView.animate(withDuration: 0.14) { self.backButtonContainer.alpha = 0.42 }
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .move)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        isBackDropActive = false
        UIView.animate(withDuration: 0.14) { self.backButtonContainer.alpha = 1.0 }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        if isBackDropActive {
            isBackDropActive = false
            UIView.animate(withDuration: 0.14) { self.backButtonContainer.alpha = 1.0 }
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        isBackDropActive = false
        UIView.animate(withDuration: 0.14) { self.backButtonContainer.alpha = 1.0 }
        let info = backDropTargetParentID()
        guard info.valid,
              let draggedID = session.localDragSession?.items.first?.localObject as? UUID else { return }
        if HomeFolderStore.shared.moveFolder(id: draggedID, into: info.parentID) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            rebuildFolderCells(animated: true)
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

    /// V187 (#28) / V188 (#16): Always resets Filter back to "Alle" when returning to Home,
    /// while deliberately PRESERVING the persisted `Sortieren nach` selection!
    func resetFilterToDefault() {
        guard selectedFilter != .all else { return }
        selectedFilter = .all
        filterButton.setTitle(HomeDocumentFilter.all.rawValue)
        filterButton.accessibilityLabel = "Filter: \(HomeDocumentFilter.all.rawValue)"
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
            if animated { m.dismissAnimated(commitPendingRename: true) } else { m.removeFromSuperview() }
        }
    }

    // MARK: - Actions

    @objc private func documentsHeadingTapped() {
        guard currentFolderID != nil else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        navigateToFolder(nil, direction: .pop)
    }

    @objc private func backTapped() {
        guard let cid = currentFolderID else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let parent = HomeFolderStore.shared.folder(withID: cid)?.parentID
        navigateToFolder(parent, direction: .pop)
    }

    @objc private func openTapped() {
        dismissPopovers(animated: false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onOpenEditor?(openButton)
    }

    @objc private func filterTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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
            self.setNeedsLayout()
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.layoutIfNeeded()
            }
            if self.activeFilterPopover === pop { self.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        pop.onSelectSort = { [weak self, weak pop] sort in
            guard let self else { return }
            self.selectedSort = sort
            HomeDocumentSort.persisted = sort
            self.rebuildFolderCells(animated: true)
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
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let existing = activeNewPopover {
            activeNewPopover = nil
            existing.dismissAnimated()
            return
        }
        dismissPopovers(animated: false)
        let anchor = newButton.convert(newButton.bounds, to: self)
        let pop = HomeNewItemPopoverOverlay(frame: bounds, anchorRect: anchor)
        pop.onSelectFolder = { [weak self, weak pop] in
            if self?.activeNewPopover === pop { self?.activeNewPopover = nil }
            pop?.dismissAnimated()
            self?.presentFolderEditor(mode: .create)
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
        dismissPopovers(animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapSettings?()
    }
}

// MARK: - Elongated Icon + Text Button (Filter & Neu)

private final class HomeLabeledIconButton: UIControl {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let highlightLayer = CALayer()
    private let assetName: String
    private var isHovered = false

    init(assetName: String, title: String) {
        self.assetName = assetName
        super.init(frame: .zero)
        isExclusiveTouch = true

        highlightLayer.opacity = 0
        layer.addSublayer(highlightLayer)

        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(14.5)
        titleLabel.textAlignment = .left
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:title:)") }

    func setTitle(_ text: String) {
        titleLabel.text = text
        setNeedsLayout()
    }

    func refreshAppearance(dark: Bool) {
        titleLabel.textColor = dark ? .white : UIColor(white: 0.12, alpha: 1)
        highlightLayer.backgroundColor = (dark ? UIColor.white : UIColor.black).cgColor
        updateHighlight(animated: false)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight(animated: true) }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateHighlight(animated: true) }
        default:
            if isHovered { isHovered = false; updateHighlight(animated: true) }
        }
    }

    private func updateHighlight(animated: Bool) {
        let targetOpacity: Float = isHighlighted ? 0.16 : (isHovered ? 0.08 : 0)
        let targetScale: CGFloat = isHighlighted ? 0.94 : 1.0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.14)
        highlightLayer.opacity = targetOpacity
        CATransaction.commit()
        let apply = {
            let t = CGAffineTransform(scaleX: targetScale, y: targetScale)
            self.iconView.transform = t
            self.titleLabel.transform = t
        }
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
        let iconSide: CGFloat = 20
        let gap: CGFloat = 8
        let textFit = ceil(titleLabel.sizeThatFits(CGSize(width: max(20, bounds.width - 42), height: bounds.height)).width)
        let contentW = min(bounds.width - 20, iconSide + gap + textFit)
        let startX = round(max(12, (bounds.width - contentW) * 0.5))
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        iconView.center = CGPoint(x: startX + iconSide * 0.5, y: bounds.midY)
        let labelX = startX + iconSide + gap
        let labelW = max(12, bounds.width - labelX - 10)
        titleLabel.bounds = CGRect(x: 0, y: 0, width: labelW, height: 22)
        titleLabel.center = CGPoint(x: labelX + labelW * 0.5, y: bounds.midY)
    }
}

// MARK: - Square Icon Button (Custom xcassets artwork)

private final class HomeSquareIconButton: UIControl {
    private let imageView = UIImageView()
    private let highlightLayer = CALayer()
    private let assetName: String
    private let tintWithInk: Bool
    private var isHovered = false

    init(assetName: String, tintWithInk: Bool) {
        self.assetName = assetName
        self.tintWithInk = tintWithInk
        super.init(frame: .zero)
        isExclusiveTouch = true

        highlightLayer.opacity = 0
        layer.addSublayer(highlightLayer)

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:tintWithInk:)") }

    func refreshAppearance(dark: Bool) {
        let base = UIImage(named: assetName, in: .module, compatibleWith: nil)
        if tintWithInk {
            imageView.image = base?.withRenderingMode(.alwaysTemplate)
            imageView.tintColor = dark ? .white : UIColor(white: 0.12, alpha: 1)
        } else {
            imageView.image = base?.withRenderingMode(.alwaysOriginal)
        }
        highlightLayer.backgroundColor = (dark ? UIColor.white : UIColor.black).cgColor
        updateHighlight(animated: false)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight(animated: true) }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateHighlight(animated: true) }
        default:
            if isHovered { isHovered = false; updateHighlight(animated: true) }
        }
    }

    private func updateHighlight(animated: Bool) {
        let targetOpacity: Float = isHighlighted ? 0.16 : (isHovered ? 0.08 : 0)
        let targetScale: CGFloat = isHighlighted ? 0.90 : 1.0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.14)
        highlightLayer.opacity = targetOpacity
        CATransaction.commit()
        let apply = { self.imageView.transform = CGAffineTransform(scaleX: targetScale, y: targetScale) }
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
        let iconSide: CGFloat = 23
        imageView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        imageView.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

// MARK: - V186 / V188 (#16): Filter + Persistent "Sortieren nach" Speech-Bubble Popover

private final class HomeFilterPopoverOverlay: UIView {
    var onSelectFilter: ((HomeDocumentFilter) -> Void)?
    var onSelectSort: ((HomeDocumentSort) -> Void)?
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private var filterRows: [HomeFilterRowButton] = []
    private let dividerView = UIView()
    private let sortHeaderLabel = UILabel()
    private var sortRows: [HomeFilterRowButton] = []

    init(frame: CGRect,
         anchorRect: CGRect,
         selectedFilter: HomeDocumentFilter,
         selectedSort: HomeDocumentSort) {
        self.anchorRect = anchorRect
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(backdropTapped)))
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        for (idx, option) in HomeDocumentFilter.allCases.enumerated() {
            let row = HomeFilterRowButton(title: option.rawValue, selected: option == selectedFilter)
            row.tag = idx
            row.addTarget(self, action: #selector(filterRowTapped(_:)), for: .touchUpInside)
            bubble.contentView.addSubview(row)
            filterRows.append(row)
        }

        dividerView.isUserInteractionEnabled = false
        bubble.contentView.addSubview(dividerView)

        sortHeaderLabel.text = "Sortieren nach"
        sortHeaderLabel.font = AppTheme.futuraDemi(11.5)
        sortHeaderLabel.isUserInteractionEnabled = false
        bubble.contentView.addSubview(sortHeaderLabel)

        for (idx, option) in HomeDocumentSort.allCases.enumerated() {
            let row = HomeFilterRowButton(title: option.rawValue, selected: option == selectedSort)
            row.tag = idx
            row.addTarget(self, action: #selector(sortRowTapped(_:)), for: .touchUpInside)
            bubble.contentView.addSubview(row)
            sortRows.append(row)
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:anchorRect:selectedFilter:selectedSort:)") }

    private func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        dividerView.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.13)
            : UIColor.black.withAlphaComponent(0.09)
        sortHeaderLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.46)
            : UIColor.black.withAlphaComponent(0.44)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds

        let rowH: CGFloat = 40
        let padV: CGFloat = 8
        let popW: CGFloat = 224
        let divH: CGFloat = 1.0 / max(1, traitCollection.displayScale)
        let headerH: CGFloat = 22
        let bodyH = padV
            + rowH * CGFloat(filterRows.count)
            + 6 + divH + 7
            + headerH + 2
            + rowH * CGFloat(sortRows.count)
            + padV
        let popH = bodyH + 12

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y = min(bounds.height - popH - 16, round(anchorRect.maxY + 8))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        var ry = padV
        for row in filterRows {
            row.frame = CGRect(x: 8, y: ry, width: popW - 16, height: rowH)
            ry += rowH
        }
        ry += 6
        dividerView.frame = CGRect(x: 12, y: ry, width: popW - 24, height: divH)
        ry += divH + 7
        sortHeaderLabel.frame = CGRect(x: 18, y: ry, width: popW - 36, height: headerH)
        ry += headerH + 2
        for row in sortRows {
            row.frame = CGRect(x: 8, y: ry, width: popW - 16, height: rowH)
            ry += rowH
        }
    }

    func presentAnimated() {
        layoutIfNeeded()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated() {
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(translationX: 0, y: -4).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }

    @objc private func backdropTapped() {
        onDismiss?()
    }

    @objc private func filterRowTapped(_ sender: HomeFilterRowButton) {
        let all = HomeDocumentFilter.allCases
        guard all.indices.contains(sender.tag) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectFilter?(all[sender.tag])
    }

    @objc private func sortRowTapped(_ sender: HomeFilterRowButton) {
        let all = HomeDocumentSort.allCases
        guard all.indices.contains(sender.tag) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectSort?(all[sender.tag])
    }
}

private final class HomeFilterRowButton: UIControl {
    private let checkView = UIImageView()
    private let titleLabel = UILabel()
    private let highlightView = UIView()
    private var isHovered = false
    private let isChecked: Bool

    init(title: String, selected: Bool) {
        self.isChecked = selected
        super.init(frame: .zero)

        highlightView.layer.cornerRadius = 10
        highlightView.layer.cornerCurve = .continuous
        highlightView.isUserInteractionEnabled = false
        highlightView.alpha = 0
        addSubview(highlightView)

        let cfg = UIImage.SymbolConfiguration(pointSize: 13.0, weight: .bold)
        checkView.image = UIImage(systemName: "checkmark", withConfiguration: cfg)
        checkView.tintColor = AppTheme.penSelection
        checkView.contentMode = .scaleAspectFit
        checkView.isHidden = !selected
        checkView.isUserInteractionEnabled = false
        addSubview(checkView)

        titleLabel.text = title
        titleLabel.font = selected ? AppTheme.futuraDemi(14.5) : AppTheme.futuraMedium(14.5)
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshColors()
        }
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:selected:)") }

    private func refreshColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        titleLabel.textColor = isChecked ? AppTheme.penSelection : AppTheme.ink
        highlightView.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.11)
            : UIColor.black.withAlphaComponent(0.06)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight() }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateHighlight() }
        default:
            if isHovered { isHovered = false; updateHighlight() }
        }
    }

    private func updateHighlight() {
        UIView.animate(withDuration: 0.12, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.highlightView.alpha = self.isHighlighted ? 1.0 : (self.isHovered ? 0.72 : 0)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightView.frame = bounds
        checkView.frame = CGRect(x: 10, y: round((bounds.height - 16) * 0.5), width: 16, height: 16)
        titleLabel.frame = CGRect(x: 34, y: 0, width: max(20, bounds.width - 44), height: bounds.height)
    }
}

// MARK: - V188 (#3 & #13): 3-Column "Neu" Speech-Bubble Popover (Larger Featured Notizbuch & Ordner)

private final class HomeNewItemPopoverOverlay: UIView {
    var onSelectFolder: (() -> Void)?
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private struct GridEntry {
        let title: String
        let assetName: String
        let isFolder: Bool
    }

    /// Top featured row: 2 slightly larger items (Notizbuch & Ordner).
    private static let featuredEntries: [GridEntry] = [
        GridEntry(title: "Notizbuch", assetName: "B01NotizbuchColor", isFolder: false),
        GridEntry(title: "Ordner",    assetName: "B02OrdnerColor",    isFolder: true),
    ]

    /// Lower 3-column grid: remaining 5 items.
    private static let secondaryEntries: [GridEntry] = [
        GridEntry(title: "Whiteboard", assetName: "B03WhiteboardColor", isFolder: false),
        GridEntry(title: "Quicknote",  assetName: "B01QuicknoteColor",  isFolder: false),
        GridEntry(title: "Import",     assetName: "B02ImportColor",     isFolder: false),
        GridEntry(title: "Chat",       assetName: "B04ChatColor",       isFolder: false),
        GridEntry(title: "Kalender",   assetName: "B04KalenderColor",   isFolder: false),
    ]

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)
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

        closeButton.setSymbol(name: "xmark", pointSize: 12.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        bubble.contentView.addSubview(closeButton)

        for entry in Self.featuredEntries {
            let tile = HomeNewGridTileButton(title: entry.title, assetName: entry.assetName, featured: true)
            tile.accessibilityLabel = entry.title
            if entry.isFolder {
                tile.addTarget(self, action: #selector(folderTapped), for: .touchUpInside)
            } else {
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

        // V188 (#3): 3-column popover with larger featured top pair (Notizbuch & Ordner).
        let cols = 3
        let padH: CGFloat = 14
        let colGap: CGFloat = 8
        let rowGap: CGFloat = 10
        let tileW: CGFloat = 88
        let tileH: CGFloat = 84
        let featuredH: CGFloat = 102
        let closeSide: CGFloat = 34
        let topPad: CGFloat = 10
        let gridTop: CGFloat = topPad + closeSide + 8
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

        closeButton.frame = CGRect(x: popW - padH - closeSide, y: topPad, width: closeSide, height: closeSide)

        // Featured pair spanning full width across the top row.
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

        // Secondary 3-column rows underneath.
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
        layoutIfNeeded()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.25, delay: 0,
                       usingSpringWithDamping: 0.87, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated() {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(translationX: 0, y: -4).scaledBy(x: 0.95, y: 0.95)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }

    @objc private func folderTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectFolder?()
    }

    @objc private func otherItemTapped() {
        // V188: Only folder creation is implemented yet; other items just close the popover.
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss?()
    }

    @objc private func dismissTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss?()
    }
}

private final class HomeNewGridTileButton: UIControl {
    private let bgView = UIView()
    private let iconView = UIImageView()
    private let label = UILabel()
    private let featured: Bool
    private var isHovered = false

    init(title: String, assetName: String, featured: Bool) {
        self.featured = featured
        super.init(frame: .zero)

        bgView.layer.cornerRadius = featured ? 17 : 15
        bgView.layer.cornerCurve = .continuous
        bgView.isUserInteractionEnabled = false
        bgView.alpha = featured ? 1.0 : 0.0
        addSubview(bgView)

        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        label.text = title
        label.font = AppTheme.futuraDemi(featured ? 13.0 : 11.5)
        label.textAlignment = .center
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.78
        label.isUserInteractionEnabled = false
        addSubview(label)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshColors()
        }
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:assetName:featured:)") }

    private func refreshColors() {
        label.textColor = AppTheme.ink
        updateState(animated: false)
    }

    override var isHighlighted: Bool {
        didSet { updateState(animated: true) }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateState(animated: true) }
        default:
            if isHovered { isHovered = false; updateState(animated: true) }
        }
    }

    private func updateState(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let baseAlpha: CGFloat = featured ? (dark ? 0.065 : 0.038) : 0.0
        let targetBgAlpha: CGFloat
        if isHighlighted {
            targetBgAlpha = dark ? 0.16 : 0.10
        } else if isHovered {
            targetBgAlpha = dark ? 0.11 : 0.065
        } else {
            targetBgAlpha = baseAlpha
        }
        let scale: CGFloat = isHighlighted ? 0.92 : (isHovered ? 1.03 : 1.0)
        let apply = {
            self.bgView.backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(targetBgAlpha)
            self.bgView.alpha = targetBgAlpha > 0.001 ? 1.0 : 0.0
            self.iconView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bgView.frame = bounds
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

        // Dimmed backdrop intentionally blocks touches and does NOT dismiss on tap outside.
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
        panel.transform = CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.95, y: 0.95)
        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.18,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(translationX: 0, y: 16).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss?()
    }
}
