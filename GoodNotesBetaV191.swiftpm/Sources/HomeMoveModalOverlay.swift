import UIKit

// MARK: - V191 (#14): Square Collapsible Tree "Bewegen" (Move) Modal

final class HomeMoveModalOverlay: UIView {
    enum Mode {
        /// Moving 1 or more pages out of `sourceDocumentID` into another notebook.
        /// Only notebooks (excluding `sourceDocumentID`) are selectable.
        case pages(sourceDocumentID: UUID, pageCount: Int, previewImage: UIImage?)

        /// Moving 1 or more folders and/or notebooks into a destination folder (or root `nil`).
        /// Only folders (including root `"Dokumente"`) are selectable; cycles and exact-same-parent
        /// when ALL selected items are already directly inside that folder are disabled.
        case libraryItems(folderIDs: Set<UUID>, documentIDs: Set<UUID>)
    }

    /// Called when moving library items into a destination folder (`nil` == root `"Dokumente"`).
    var onConfirmMoveItems: ((_ targetFolderID: UUID?) -> Void)?
    /// Called when moving pages into a destination notebook ID.
    var onConfirmMovePages: ((_ targetDocumentID: UUID) -> Void)?
    var onDismiss: (() -> Void)?

    private let mode: Mode
    private let backdropView = UIView()
    private let panel = UIView()
    private let headerBar = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()

    // Top selection summary
    private let summaryBox = UIView()
    private let previewStackWrap = UIView()
    private let stackShadow2 = UIView()
    private let stackShadow1 = UIView()
    private let previewCard = UIView()
    private let previewImageView = UIImageView()
    private let previewFolderGraphic = HomeFolderGraphicView()
    private let summaryTitleLabel = UILabel()
    private let summarySubLabel = UILabel()
    private let summaryDivider = UIView()

    // Collapsible tree list
    private let treeScroll = UIScrollView()
    private var rowControls: [MoveTreeRowControl] = []

    // Bottom green "Bewegen" button
    private let footerDivider = UIView()
    private let moveButton = UIButton(type: .system)

    // Tree state
    private var expandedFolderIDs: Set<UUID> = []
    private enum Selection: Equatable {
        case rootFolder
        case folder(UUID)
        case document(UUID)
    }
    private var selection: Selection? {
        didSet { updateMoveButtonState() }
    }

    private struct TreeNode {
        enum Kind {
            case rootDokumente
            case folder(HomeFolderItem)
            case document(HomeDocumentItem)
        }
        let kind: Kind
        let depth: Int
        let hasChildren: Bool
        let isExpanded: Bool
        let isSelectable: Bool
        let isSelected: Bool
        let disabledReason: String?
    }

    init(mode: Mode) {
        self.mode = mode
        super.init(frame: .zero)
        // Auto-expand ancestor folders of the source doc or selected items for convenience.
        preExpandRelevantBranches()
        buildUI()
        configureSummary()
        rebuildTreeRows(animated: false)
        updateMoveButtonState()
    }

    required init?(coder: NSCoder) { fatalError("Use init(mode:)") }

    private func preExpandRelevantBranches() {
        switch mode {
        case .pages(let srcID, _, _):
            if let doc = DocumentLibraryStore.shared.document(withID: srcID) {
                expandAncestors(of: doc.parentID)
            }
        case .libraryItems(let fIDs, let dIDs):
            for fid in fIDs {
                if let f = HomeFolderStore.shared.folder(withID: fid) {
                    expandAncestors(of: f.parentID)
                }
            }
            for did in dIDs {
                if let d = DocumentLibraryStore.shared.document(withID: did) {
                    expandAncestors(of: d.parentID)
                }
            }
        }
    }

    private func expandAncestors(of folderID: UUID?) {
        var cur = folderID
        var guardSet = Set<UUID>()
        while let id = cur, guardSet.insert(id).inserted {
            expandedFolderIDs.insert(id)
            cur = HomeFolderStore.shared.folder(withID: id)?.parentID
        }
    }

    private func buildUI() {
        backgroundColor = .clear
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.36)
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.cornerCurve = .continuous
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 24
        panel.layer.shadowOffset = CGSize(width: 0, height: 10)
        panel.clipsToBounds = true
        addSubview(panel)

        headerBar.backgroundColor = AppTheme.surface
        panel.addSubview(headerBar)

        titleLabel.text = "Bewegen"
        titleLabel.font = AppTheme.futuraDemi(18)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        headerDivider.backgroundColor = AppTheme.border
        headerBar.addSubview(headerDivider)

        summaryBox.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.14, alpha: 1)
                : UIColor(red: 0.955, green: 0.965, blue: 0.958, alpha: 1)
        }
        panel.addSubview(summaryBox)
        summaryBox.addSubview(previewStackWrap)

        for sv in [stackShadow2, stackShadow1] {
            sv.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark ? UIColor(white: 0.24, alpha: 1) : .white
            }
            sv.layer.cornerRadius = 6
            sv.layer.cornerCurve = .continuous
            sv.layer.borderWidth = 0.6
            sv.layer.borderColor = UIColor.black.withAlphaComponent(0.14).cgColor
            sv.layer.shadowColor = UIColor.black.cgColor
            sv.layer.shadowOpacity = 0.12
            sv.layer.shadowRadius = 4
            sv.layer.shadowOffset = CGSize(width: 0, height: 2)
            sv.isHidden = true
            previewStackWrap.addSubview(sv)
        }

        previewCard.backgroundColor = .white
        previewCard.layer.cornerRadius = 6
        previewCard.layer.cornerCurve = .continuous
        previewCard.layer.shadowColor = UIColor.black.cgColor
        previewCard.layer.shadowOpacity = 0.16
        previewCard.layer.shadowRadius = 6
        previewCard.layer.shadowOffset = CGSize(width: 0, height: 3)
        previewStackWrap.addSubview(previewCard)

        previewImageView.contentMode = .scaleAspectFill
        previewImageView.layer.cornerRadius = 6
        previewImageView.layer.cornerCurve = .continuous
        previewImageView.clipsToBounds = true
        previewCard.addSubview(previewImageView)

        previewFolderGraphic.isHidden = true
        previewStackWrap.addSubview(previewFolderGraphic)

        summaryTitleLabel.font = AppTheme.futuraDemi(16)
        summaryTitleLabel.textColor = AppTheme.ink
        summaryBox.addSubview(summaryTitleLabel)

        summarySubLabel.font = AppTheme.futuraMedium(12.5)
        summarySubLabel.textColor = .secondaryLabel
        summaryBox.addSubview(summarySubLabel)

        summaryDivider.backgroundColor = AppTheme.border
        summaryBox.addSubview(summaryDivider)

        treeScroll.backgroundColor = AppTheme.surface
        treeScroll.showsHorizontalScrollIndicator = false
        treeScroll.alwaysBounceVertical = true
        panel.addSubview(treeScroll)

        footerDivider.backgroundColor = AppTheme.border
        panel.addSubview(footerDivider)

        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = AppTheme.penSelection
        cfg.baseForegroundColor = .white
        cfg.title = "Bewegen"
        cfg.cornerStyle = .capsule
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(16.5)
            return out
        }
        moveButton.configuration = cfg
        moveButton.addTarget(self, action: #selector(moveTapped), for: .touchUpInside)
        panel.addSubview(moveButton)
    }

    private func configureSummary() {
        switch mode {
        case .pages(_, let count, let previewImage):
            summaryTitleLabel.text = count == 1 ? "1 Seite" : "\(count) Seiten"
            summarySubLabel.text = "Ziel-Notizbuch auswählen (wird am Ende angehängt)"
            previewFolderGraphic.isHidden = true
            previewCard.isHidden = false
            previewImageView.image = previewImage
            stackShadow1.isHidden = count <= 1
            stackShadow2.isHidden = count <= 2

        case .libraryItems(let fIDs, let dIDs):
            let fc = fIDs.count
            let dc = dIDs.count
            let total = fc + dc
            if fc > 0 && dc == 0 {
                summaryTitleLabel.text = fc == 1 ? "1 Ordner" : "\(fc) Ordner"
            } else if dc > 0 && fc == 0 {
                summaryTitleLabel.text = dc == 1 ? "1 Notizbuch" : "\(dc) Notizbücher"
            } else {
                summaryTitleLabel.text = "\(total) Elemente"
            }
            summarySubLabel.text = "Zielordner auswählen"
            stackShadow1.isHidden = total <= 1
            stackShadow2.isHidden = total <= 2

            if fc > 0 && dc == 0, let firstID = fIDs.first,
               let folder = HomeFolderStore.shared.folder(withID: firstID) {
                previewCard.isHidden = true
                previewFolderGraphic.isHidden = false
                previewFolderGraphic.colorHex = folder.colorHex
                previewFolderGraphic.iconName = folder.iconName
                stackShadow1.isHidden = true
                stackShadow2.isHidden = true
            } else if let firstDocID = dIDs.first,
                      let doc = DocumentLibraryStore.shared.document(withID: firstDocID) {
                previewFolderGraphic.isHidden = true
                previewCard.isHidden = false
                if let cached = DocumentLibraryStore.shared.cachedThumbnail(for: doc) {
                    previewImageView.image = cached
                } else {
                    DocumentLibraryStore.shared.loadThumbnail(for: doc) { [weak self] _, img in
                        self?.previewImageView.image = img
                    }
                }
            } else if let firstID = fIDs.first,
                      let folder = HomeFolderStore.shared.folder(withID: firstID) {
                previewCard.isHidden = true
                previewFolderGraphic.isHidden = false
                previewFolderGraphic.colorHex = folder.colorHex
                previewFolderGraphic.iconName = folder.iconName
            }
        }
    }

    // MARK: - Tree Construction

    private func allItemsAlreadyDirectlyIn(_ targetFolderID: UUID?) -> Bool {
        guard case .libraryItems(let fIDs, let dIDs) = mode else { return false }
        let total = fIDs.count + dIDs.count
        guard total > 0 else { return true }
        for fid in fIDs {
            if HomeFolderStore.shared.folder(withID: fid)?.parentID != targetFolderID {
                return false
            }
        }
        for did in dIDs {
            if DocumentLibraryStore.shared.document(withID: did)?.parentID != targetFolderID {
                return false
            }
        }
        return true
    }

    private func canSelectFolder(_ targetFolderID: UUID?) -> (Bool, String?) {
        switch mode {
        case .pages:
            return (false, nil)
        case .libraryItems(let fIDs, _):
            for fid in fIDs {
                if !HomeFolderStore.shared.canMoveFolder(id: fid, into: targetFolderID) {
                    return (false, "Eigener Ordner")
                }
            }
            if allItemsAlreadyDirectlyIn(targetFolderID) {
                return (false, "Aktueller Ort")
            }
            return (true, nil)
        }
    }

    private func buildFlattenedNodes() -> [TreeNode] {
        var nodes: [TreeNode] = []
        let includeDocs: Bool
        let rootSelectable: Bool
        let rootReason: String?

        switch mode {
        case .pages:
            includeDocs = true
            rootSelectable = false
            rootReason = nil
        case .libraryItems:
            includeDocs = true
            let check = canSelectFolder(nil)
            rootSelectable = check.0
            rootReason = check.1
        }

        // Root `"Dokumente"`: NO icon, ALWAYS expanded!
        nodes.append(TreeNode(
            kind: .rootDokumente,
            depth: 0,
            hasChildren: false,
            isExpanded: true,
            isSelectable: rootSelectable,
            isSelected: selection == .rootFolder,
            disabledReason: rootReason
        ))

        appendChildren(of: nil, depth: 1, includeDocs: includeDocs, into: &nodes)
        return nodes
    }

    private func appendChildren(of parentID: UUID?, depth: Int, includeDocs: Bool, into nodes: inout [TreeNode]) {
        let childFolders = HomeFolderStore.shared.folders(in: parentID, sortedBy: .alphabet)
        let childDocs = includeDocs
            ? DocumentLibraryStore.shared.activeDocuments(in: parentID)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            : []

        for folder in childFolders {
            let subFolders = HomeFolderStore.shared.folders(in: folder.id, sortedBy: .alphabet)
            let subDocs = includeDocs ? DocumentLibraryStore.shared.activeDocuments(in: folder.id) : []
            let hasKids = !subFolders.isEmpty || !subDocs.isEmpty
            let expanded = hasKids && expandedFolderIDs.contains(folder.id)
            let check = canSelectFolder(folder.id)
            nodes.append(TreeNode(
                kind: .folder(folder),
                depth: depth,
                hasChildren: hasKids,
                isExpanded: expanded,
                isSelectable: check.0,
                isSelected: selection == .folder(folder.id),
                disabledReason: check.1
            ))
            if expanded {
                appendChildren(of: folder.id, depth: depth + 1, includeDocs: includeDocs, into: &nodes)
            }
        }

        for doc in childDocs {
            let selectable: Bool
            let reason: String?
            switch mode {
            case .pages(let srcID, _, _):
                if doc.id == srcID {
                    selectable = false
                    reason = "Aktuell"
                } else {
                    selectable = true
                    reason = nil
                }
            case .libraryItems:
                // Only folders can receive folders/notebooks.
                selectable = false
                reason = nil
            }
            nodes.append(TreeNode(
                kind: .document(doc),
                depth: depth,
                hasChildren: false,
                isExpanded: false,
                isSelectable: selectable,
                isSelected: selection == .document(doc.id),
                disabledReason: reason
            ))
        }
    }

    private func rebuildTreeRows(animated: Bool) {
        for r in rowControls { r.removeFromSuperview() }
        rowControls.removeAll()

        let nodes = buildFlattenedNodes()
        for node in nodes {
            let row = MoveTreeRowControl()
            switch node.kind {
            case .rootDokumente:
                row.configureRoot(
                    title: "Dokumente",
                    selectable: node.isSelectable,
                    selected: node.isSelected,
                    badgeText: node.disabledReason
                )
                row.onTapRow = { [weak self] in
                    guard let self, node.isSelectable else { return }
                    self.selection = .rootFolder
                    self.rebuildTreeRows(animated: false)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            case .folder(let folder):
                row.configureFolder(
                    folder,
                    depth: node.depth,
                    hasChildren: node.hasChildren,
                    expanded: node.isExpanded,
                    selectable: node.isSelectable,
                    selected: node.isSelected,
                    badgeText: node.disabledReason
                )
                row.onTapChevron = { [weak self] in
                    self?.toggleExpand(folder.id)
                }
                row.onTapRow = { [weak self] in
                    guard let self else { return }
                    if case .pages = self.mode {
                        // In page-move mode, tapping a folder row toggles expand/collapse directly!
                        if node.hasChildren {
                            self.toggleExpand(folder.id)
                        }
                    } else if node.isSelectable {
                        self.selection = .folder(folder.id)
                        self.rebuildTreeRows(animated: false)
                        UISelectionFeedbackGenerator().selectionChanged()
                    } else if node.hasChildren {
                        self.toggleExpand(folder.id)
                    }
                }
            case .document(let doc):
                let showDimmed: Bool
                if case .libraryItems = mode { showDimmed = true } else { showDimmed = !node.isSelectable }
                row.configureDocument(
                    doc,
                    depth: node.depth,
                    selectable: node.isSelectable,
                    selected: node.isSelected,
                    dimmed: showDimmed,
                    badgeText: node.disabledReason
                )
                row.onTapRow = { [weak self] in
                    guard let self, node.isSelectable else { return }
                    self.selection = .document(doc.id)
                    self.rebuildTreeRows(animated: false)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            treeScroll.addSubview(row)
            rowControls.append(row)
        }

        if animated {
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutTreeRows()
            }
        } else {
            layoutTreeRows()
        }
    }

    private func toggleExpand(_ folderID: UUID) {
        if expandedFolderIDs.contains(folderID) {
            expandedFolderIDs.remove(folderID)
        } else {
            expandedFolderIDs.insert(folderID)
        }
        rebuildTreeRows(animated: true)
    }

    private func updateMoveButtonState() {
        let enabled = (selection != nil)
        moveButton.isEnabled = enabled
        UIView.animate(withDuration: 0.16) {
            self.moveButton.alpha = enabled ? 1.0 : 0.42
        }
    }

    // MARK: - Animations & Actions

    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.26, delay: 0,
                       usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeTapped() {
        dismissAnimated { [weak self] in self?.onDismiss?() }
    }

    @objc private func moveTapped() {
        guard let sel = selection else { return }
        HomePencilHaptics.confirmImpact(in: moveButton)
        dismissAnimated { [weak self] in
            guard let self else { return }
            switch sel {
            case .rootFolder:
                self.onConfirmMoveItems?(nil)
            case .folder(let fid):
                self.onConfirmMoveItems?(fid)
            case .document(let did):
                self.onConfirmMovePages?(did)
            }
            self.onDismiss?()
        }
    }

    // MARK: - Layout (Square Modal!)

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let side = min(520, max(300, min(bounds.width - 36, bounds.height - 44)))
        panel.frame = CGRect(
            x: round((bounds.width - side) * 0.5),
            y: round((bounds.height - side) * 0.5),
            width: side, height: side
        )

        let headerH: CGFloat = 56
        headerBar.frame = CGRect(x: 0, y: 0, width: side, height: headerH)
        let btnSide: CGFloat = 36
        closeButton.frame = CGRect(x: side - 14 - btnSide, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 56, y: 0, width: side - 112, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: side, height: 0.6)

        let summaryH: CGFloat = 78
        summaryBox.frame = CGRect(x: 0, y: headerH, width: side, height: summaryH)
        summaryDivider.frame = CGRect(x: 0, y: summaryH - 0.6, width: side, height: 0.6)

        let prevW: CGFloat = 46
        let prevH: CGFloat = 56
        previewStackWrap.frame = CGRect(x: 20, y: (summaryH - prevH) * 0.5, width: prevW + 10, height: prevH)
        previewCard.frame = CGRect(x: 0, y: 2, width: prevW - 2, height: prevH - 4)
        previewImageView.frame = previewCard.bounds
        previewCard.layer.shadowPath = UIBezierPath(roundedRect: previewCard.bounds, cornerRadius: 6).cgPath
        stackShadow1.frame = previewCard.frame.offsetBy(dx: 4, dy: -2)
        stackShadow2.frame = previewCard.frame.offsetBy(dx: 8, dy: -4)
        previewFolderGraphic.frame = CGRect(x: -2, y: 6, width: prevW + 8, height: prevH - 12)

        let tx = previewStackWrap.frame.maxX + 14
        summaryTitleLabel.frame = CGRect(x: tx, y: 18, width: side - tx - 18, height: 22)
        summarySubLabel.frame = CGRect(x: tx, y: 41, width: side - tx - 18, height: 18)

        let footerH: CGFloat = 76
        footerDivider.frame = CGRect(x: 0, y: side - footerH, width: side, height: 0.6)
        moveButton.frame = CGRect(x: 20, y: side - footerH + 14, width: side - 40, height: 48)

        let listTop = summaryBox.frame.maxY
        treeScroll.frame = CGRect(x: 0, y: listTop, width: side, height: max(40, side - footerH - listTop))
        layoutTreeRows()
    }

    private func layoutTreeRows() {
        let w = treeScroll.bounds.width
        let rowH: CGFloat = 46
        var y: CGFloat = 8
        for row in rowControls {
            row.frame = CGRect(x: 12, y: y, width: max(80, w - 24), height: rowH)
            y += rowH + 2
        }
        treeScroll.contentSize = CGSize(width: w, height: y + 8)
    }
}

private final class MoveTreeRowControl: UIControl {
    var onTapRow: (() -> Void)?
    var onTapChevron: (() -> Void)?

    private var depth: Int = 0
    private var showsIcon: Bool = true
    private var isFolderIcon: Bool = false
    private var hasChevron: Bool = false
    private var isSelectedRow: Bool = false

    private let folderIcon = HomeFolderGraphicView()
    private let docThumbWrap = UIView()
    private let docThumbView = UIImageView()
    private let nameLabel = UILabel()
    private let badgeLabel = UILabel()
    private let chevronButton = UIButton(type: .system)
    private let checkView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 13
        layer.cornerCurve = .continuous
        addTarget(self, action: #selector(rowTapped), for: .touchUpInside)

        folderIcon.isUserInteractionEnabled = false
        addSubview(folderIcon)

        docThumbWrap.isUserInteractionEnabled = false
        docThumbWrap.backgroundColor = .white
        docThumbWrap.layer.cornerRadius = 4
        docThumbWrap.layer.cornerCurve = .continuous
        docThumbWrap.layer.borderWidth = 0.6
        docThumbWrap.layer.borderColor = UIColor.black.withAlphaComponent(0.16).cgColor
        addSubview(docThumbWrap)

        docThumbView.contentMode = .scaleAspectFill
        docThumbView.layer.cornerRadius = 4
        docThumbView.clipsToBounds = true
        docThumbWrap.addSubview(docThumbView)

        nameLabel.font = AppTheme.futuraMedium(15)
        nameLabel.textColor = AppTheme.ink
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        addSubview(nameLabel)

        badgeLabel.font = AppTheme.futuraMedium(11.5)
        badgeLabel.textColor = .tertiaryLabel
        badgeLabel.textAlignment = .right
        badgeLabel.isUserInteractionEnabled = false
        addSubview(badgeLabel)

        checkView.image = UIImage(systemName: "checkmark.circle.fill",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold))
        checkView.tintColor = AppTheme.penSelection
        checkView.contentMode = .scaleAspectFit
        checkView.isUserInteractionEnabled = false
        checkView.isHidden = true
        addSubview(checkView)

        chevronButton.setImage(UIImage(systemName: "chevron.right",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)),
                               for: .normal)
        chevronButton.tintColor = .secondaryLabel
        chevronButton.addTarget(self, action: #selector(chevronTapped), for: .touchUpInside)
        addSubview(chevronButton)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configureRoot(title: String, selectable: Bool, selected: Bool, badgeText: String?) {
        depth = 0
        showsIcon = false
        hasChevron = false
        folderIcon.isHidden = true
        docThumbWrap.isHidden = true
        chevronButton.isHidden = true
        nameLabel.text = title
        nameLabel.font = AppTheme.futuraDemi(15.5)
        badgeLabel.text = badgeText
        badgeLabel.isHidden = badgeText == nil
        applySelectionStyle(selected: selected, dimmed: !selectable && badgeText != nil)
        setNeedsLayout()
    }

    func configureFolder(_ folder: HomeFolderItem, depth: Int, hasChildren: Bool,
                         expanded: Bool, selectable: Bool, selected: Bool, badgeText: String?) {
        self.depth = depth
        showsIcon = true
        isFolderIcon = true
        hasChevron = hasChildren
        folderIcon.isHidden = false
        folderIcon.colorHex = folder.colorHex
        folderIcon.iconName = folder.iconName
        docThumbWrap.isHidden = true
        nameLabel.text = folder.name
        nameLabel.font = selected ? AppTheme.futuraDemi(15) : AppTheme.futuraMedium(15)
        badgeLabel.text = badgeText
        badgeLabel.isHidden = badgeText == nil
        chevronButton.isHidden = !hasChildren
        chevronButton.transform = expanded ? CGAffineTransform(rotationAngle: .pi * 0.5) : .identity
        applySelectionStyle(selected: selected, dimmed: !selectable && badgeText != nil)
        setNeedsLayout()
    }

    func configureDocument(_ doc: HomeDocumentItem, depth: Int, selectable: Bool,
                           selected: Bool, dimmed: Bool, badgeText: String?) {
        self.depth = depth
        showsIcon = true
        isFolderIcon = false
        hasChevron = false
        folderIcon.isHidden = true
        docThumbWrap.isHidden = false
        chevronButton.isHidden = true
        nameLabel.text = doc.name
        nameLabel.font = selected ? AppTheme.futuraDemi(15) : AppTheme.futuraMedium(15)
        badgeLabel.text = badgeText
        badgeLabel.isHidden = badgeText == nil
        if let cached = DocumentLibraryStore.shared.cachedThumbnail(for: doc) {
            docThumbView.image = cached
        } else {
            docThumbView.image = nil
            DocumentLibraryStore.shared.loadThumbnail(for: doc) { [weak self] _, img in
                self?.docThumbView.image = img
            }
        }
        applySelectionStyle(selected: selected, dimmed: dimmed)
        setNeedsLayout()
    }

    private func applySelectionStyle(selected: Bool, dimmed: Bool) {
        isSelectedRow = selected
        checkView.isHidden = !selected
        if selected {
            backgroundColor = AppTheme.penSelection.withAlphaComponent(0.16)
            layer.borderWidth = 1.4
            layer.borderColor = AppTheme.penSelection.cgColor
            nameLabel.textColor = AppTheme.penSelection
            alpha = 1.0
        } else {
            backgroundColor = .clear
            layer.borderWidth = 0
            layer.borderColor = nil
            nameLabel.textColor = AppTheme.ink
            alpha = dimmed ? 0.45 : 1.0
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard !isSelectedRow else { return }
            backgroundColor = isHighlighted ? AppTheme.ink.withAlphaComponent(0.06) : .clear
        }
    }

    @objc private func rowTapped() { onTapRow?() }
    @objc private func chevronTapped() { onTapChevron?() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        let indent: CGFloat = 12 + CGFloat(min(6, depth)) * 20
        var x = indent
        if showsIcon {
            if isFolderIcon {
                folderIcon.frame = CGRect(x: x, y: (h - 24) * 0.5, width: 28, height: 24)
            } else {
                docThumbWrap.frame = CGRect(x: x + 3, y: (h - 28) * 0.5, width: 22, height: 28)
                docThumbView.frame = docThumbWrap.bounds
            }
            x += 38
        }
        var rightX = bounds.width - 8
        if hasChevron {
            chevronButton.frame = CGRect(x: rightX - 34, y: (h - 34) * 0.5, width: 34, height: 34)
            rightX = chevronButton.frame.minX - 2
        }
        if isSelectedRow {
            checkView.frame = CGRect(x: rightX - 22, y: (h - 22) * 0.5, width: 22, height: 22)
            rightX = checkView.frame.minX - 6
        }
        if !badgeLabel.isHidden {
            let bw = min(92, ceil(badgeLabel.sizeThatFits(CGSize(width: 110, height: h)).width))
            badgeLabel.frame = CGRect(x: rightX - bw, y: 0, width: bw, height: h)
            rightX = badgeLabel.frame.minX - 8
        }
        nameLabel.frame = CGRect(x: x, y: 0, width: max(40, rightX - x), height: h)
    }
}
