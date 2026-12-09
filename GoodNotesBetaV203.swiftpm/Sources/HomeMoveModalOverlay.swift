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
    /// Row count before the last rebuild — lets the expand animation only animate new rows.
    /// V203 (#22): centre the moved object's path once the scroll view has a real
    /// size (at init the bounds are still zero, so the original call did nothing).
    private var pendingInitialScroll = true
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
        enablePageDragging()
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
        // V200 (#22): nothing is dimmed — the move window sits on the same un-dimmed sheet as
        // the other embedded modals, so the library stays readable behind it.
        backdropView.backgroundColor = .clear
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 24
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

        // V200 (#22): one shared background — the list sits directly on the panel surface.
        treeScroll.backgroundColor = .clear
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
            summarySubLabel.text = "Ziel-Notizbuch auswählen"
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
                    // V203 (#22): no badge at all — the spec asks for no "eigener Ordner"
                    // style marking; the row just isn't droppable (grey press feedback only).
                    return (false, nil)
                }
            }
            if allItemsAlreadyDirectlyIn(targetFolderID) {
                return (false, nil)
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
            // V203 (#22): the object being moved must not be listed again
            // ("das bewegte Objekt darf da unten nicht nochmal stehen").
            if case .libraryItems(let fIDs, _) = mode, fIDs.contains(folder.id) { continue }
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
            // V203 (#22): same for a notebook being moved — never list it twice.
            if case .libraryItems(_, let dIDs) = mode, dIDs.contains(doc.id) { continue }
            let selectable: Bool
            let reason: String?
            switch mode {
            case .pages(let srcID, _, _):
                if doc.id == srcID {
                    selectable = false
                    // V203 (#22): no "Aktuell" badge — grey press feedback only.
                    reason = nil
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

    private func rebuildTreeRows(animated: Bool,
                                 chevronFolder: UUID? = nil,
                                 chevronToExpanded: Bool = true) {
        // V203 (#22): rows that already existed glide from their old position to the
        // new one; only genuinely new rows grow out of zero height right below the
        // toggled folder and the chevron rotates — instead of every row snapping to
        // the origin and redoing its size ("alles macht seine Größe neu").
        let oldRows = rowControls
        var oldFrames: [String: CGRect] = [:]
        for r in oldRows {
            oldFrames[Self.rowKey(folder: r.representedFolderID, document: r.representedDocumentID)] = r.frame
            r.removeFromSuperview()
        }
        rowControls.removeAll()

        let nodes = buildFlattenedNodes()
        var newKeys: Set<String> = []
        for node in nodes {
            let row = MoveTreeRowControl()
            switch node.kind {
            case .rootDokumente: newKeys.insert("root")
            case .folder(let f): newKeys.insert("f" + f.id.uuidString)
            case .document(let d): newKeys.insert("d" + d.id.uuidString)
            }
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
                // V203 (#22): rows are never dimmed — everything stays fully readable
                // and only shows the grey press feedback (spec: "nicht abgedunkelt").
                row.configureDocument(
                    doc,
                    depth: node.depth,
                    selectable: node.isSelectable,
                    selected: node.isSelected,
                    badgeText: node.disabledReason
                )
                row.onTapRow = { [weak self] in
                    guard let self, node.isSelectable else { return }
                    self.selection = .document(doc.id)
                    self.rebuildTreeRows(animated: false)
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                // V200 (#22): a page dragged from the summary can be dropped straight here.
                if case .pages = mode {
                    row.onDropHover = { [weak row] hovering in
                        row?.setDropHighlight(hovering)
                    }
                    row.onDropDocument = { [weak self] did in
                        self?.acceptPageDrop(on: did)
                    }
                }
            }
            treeScroll.addSubview(row)
            rowControls.append(row)
        }

        if animated {
            // V203 (#22): children that just collapsed stay visible a moment and
            // shrink away instead of popping out instantly.
            var vanishingRows: [MoveTreeRowControl] = []
            for r in oldRows where !newKeys.contains(Self.rowKey(folder: r.representedFolderID,
                                                                document: r.representedDocumentID)) {
                treeScroll.addSubview(r)
                r.isUserInteractionEnabled = false
                r.clipsToBounds = true
                vanishingRows.append(r)
            }
            layoutTreeRows()
            for row in rowControls {
                if let oldFrame = oldFrames[Self.rowKey(folder: row.representedFolderID,
                                                        document: row.representedDocumentID)] {
                    row.frame = oldFrame
                } else {
                    // New row: grow downward from zero height at its final spot.
                    var f = row.frame
                    f.size.height = 0
                    row.frame = f
                    row.alpha = 0
                    row.clipsToBounds = true
                }
            }
            if let folder = chevronFolder,
               let row = rowControls.first(where: { $0.representedFolderID == folder }) {
                row.prepareChevronFlip(toExpanded: chevronToExpanded)
            }
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutTreeRows()
                for row in self.rowControls { row.alpha = 1 }
                for ghost in vanishingRows {
                    var f = ghost.frame
                    f.size.height = 0
                    ghost.frame = f
                    ghost.alpha = 0
                }
                if let folder = chevronFolder,
                   let row = self.rowControls.first(where: { $0.representedFolderID == folder }) {
                    row.finishChevronFlip(toExpanded: chevronToExpanded)
                }
            } completion: { _ in
                for ghost in vanishingRows { ghost.removeFromSuperview() }
                for row in self.rowControls { row.clipsToBounds = false }
            }
        } else {
            layoutTreeRows()
        }
        scrollPathIntoViewCentered(animated: animated)
    }

    /// Stable identity of a tree row across rebuilds (root / folder / document).
    private static func rowKey(folder: UUID?, document: UUID?) -> String {
        if let folder { return "f" + folder.uuidString }
        if let document { return "d" + document.uuidString }
        return "root"
    }

    /// V200 (#22): the expanded path is scrolled into the middle of the list so the user always
    /// sees where the item currently lives, even in a deep hierarchy.
    private func scrollPathIntoViewCentered(animated: Bool) {
        guard treeScroll.bounds.height > 0 else { return }
        guard let selector = selection ?? preferredPathFolderID().map({ Selection.folder($0) }) else { return }
        let index: Int?
        switch selector {
        case .rootFolder: index = 0
        case .folder(let id): index = rowControls.firstIndex { $0.representedFolderID == id }
        case .document(let id): index = rowControls.firstIndex { $0.representedDocumentID == id }
        }
        guard let index, rowControls.indices.contains(index) else { return }
        let row = rowControls[index]
        let target = max(0, min(treeScroll.contentSize.height - treeScroll.bounds.height,
                                row.frame.midY - treeScroll.bounds.height * 0.5))
        guard target >= 0 else { return }
        treeScroll.setContentOffset(CGPoint(x: 0, y: target), animated: animated)
    }

    /// The folder whose branch should be visible when nothing is selected yet.
    private func preferredPathFolderID() -> UUID? {
        switch mode {
        case .pages(let srcID, _, _):
            return DocumentLibraryStore.shared.document(withID: srcID)?.parentID
        case .libraryItems(let fIDs, let dIDs):
            if let fid = fIDs.first { return HomeFolderStore.shared.folder(withID: fid)?.parentID }
            if let did = dIDs.first { return DocumentLibraryStore.shared.document(withID: did)?.parentID }
            return nil
        }
    }

    private func toggleExpand(_ folderID: UUID) {
        if expandedFolderIDs.contains(folderID) {
            expandedFolderIDs.remove(folderID)
        } else {
            expandedFolderIDs.insert(folderID)
        }
        // V203 (#22): pass the toggled folder so its chevron rotates with the animation.
        rebuildTreeRows(animated: true,
                        chevronFolder: folderID,
                        chevronToExpanded: expandedFolderIDs.contains(folderID))
    }

    private func updateMoveButtonState() {
        let enabled = (selection != nil)
        moveButton.isEnabled = enabled
        UIView.animate(withDuration: 0.16) {
            self.moveButton.alpha = enabled ? 1.0 : 0.42
        }
    }

    // MARK: - V200 (#22): Seite direkt ins Ziel-Notizbuch ziehen

    /// In page mode the preview stack is a drag source, so the user can pull the page(s) straight
    /// onto a notebook row in the tree instead of tapping the row and then „Bewegen“.
    private func enablePageDragging() {
        guard case .pages = mode else { return }
        previewStackWrap.isUserInteractionEnabled = true
        previewStackWrap.addInteraction(UIDragInteraction(delegate: self))
    }

    fileprivate func makePageDragItem() -> UIDragItem {
        let identifier = NSItemProvider(object: "goodnotes-page-move" as NSString)
        let item = UIDragItem(itemProvider: identifier)
        item.localObject = "goodnotes-page-move"
        return item
    }

    fileprivate func previewForPageDrag() -> UITargetedDragPreview? {
        let params = UIDragPreviewParameters()
        params.backgroundColor = .clear
        return UITargetedDragPreview(view: previewStackWrap, parameters: params)
    }

    fileprivate func acceptPageDrop(on documentID: UUID) {
        HomePencilHaptics.confirmImpact(in: panel)
        selection = .document(documentID)
        rebuildTreeRows(animated: false)
        moveTapped()
    }

    // MARK: - Animations & Actions

    func presentAnimated() {
        layoutIfNeeded()
        // V200 (#22): same presentation as every other embedded modal — pure opacity fade,
        // no scale pop, and the same 0.22 s ease-out curve.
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

    // MARK: - Layout (V200 #22: 760 × 740 sheet, same as the other embedded modals)

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        // V203 (#22): exactly the settings window's geometry — square, clamped the
        // same way (see the settings modal layout in TextPopoversViewController).
        let side = min(min(bounds.width - 56, bounds.height - 72), 620)
        let panelH = side
        panel.frame = CGRect(
            x: round((bounds.width - side) * 0.5),
            y: round((bounds.height - panelH) * 0.5),
            width: side, height: panelH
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
        // V200 (#22): preview + text form a centred group instead of hugging the left edge.
        let previewBlockW = prevW + 10
        let textMaxW = max(140, side - previewBlockW - 80)
        let titleW = min(textMaxW, ceil(summaryTitleLabel.intrinsicContentSize.width) + 2)
        let subW = min(textMaxW, ceil(summarySubLabel.intrinsicContentSize.width) + 2)
        let textW = max(titleW, subW)
        let groupW = previewBlockW + 14 + textW
        let groupX = max(18, round((side - groupW) * 0.5))
        previewStackWrap.frame = CGRect(x: groupX, y: (summaryH - prevH) * 0.5, width: previewBlockW, height: prevH)
        previewCard.frame = CGRect(x: 0, y: 2, width: prevW - 2, height: prevH - 4)
        previewImageView.frame = previewCard.bounds
        previewCard.layer.shadowPath = UIBezierPath(roundedRect: previewCard.bounds, cornerRadius: 6).cgPath
        stackShadow1.frame = previewCard.frame.offsetBy(dx: 4, dy: -2)
        stackShadow2.frame = previewCard.frame.offsetBy(dx: 8, dy: -4)
        previewFolderGraphic.frame = CGRect(x: -2, y: 6, width: prevW + 8, height: prevH - 12)

        let tx = previewStackWrap.frame.maxX + 14
        summaryTitleLabel.frame = CGRect(x: tx, y: 18, width: textW, height: 22)
        summarySubLabel.frame = CGRect(x: tx, y: 41, width: textW, height: 18)
        // V200 (#22): the summary reads as one centred block, not as ragged-left text.
        summaryTitleLabel.textAlignment = .center
        summarySubLabel.textAlignment = .center

        let footerH: CGFloat = 76
        footerDivider.frame = CGRect(x: 0, y: panelH - footerH, width: side, height: 0.6)
        moveButton.frame = CGRect(x: 20, y: panelH - footerH + 14, width: side - 40, height: 48)

        let listTop = summaryBox.frame.maxY
        treeScroll.frame = CGRect(x: 0, y: listTop, width: side, height: max(40, panelH - footerH - listTop))
        layoutTreeRows()
        // V203 (#22): the moved object's path starts expanded AND centred — the
        // init-time call ran against a zero-sized scroll view and did nothing.
        if pendingInitialScroll, treeScroll.bounds.height > 0 {
            pendingInitialScroll = false
            scrollPathIntoViewCentered(animated: false)
        }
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
    /// V200 (#22): identity so the list can scroll a specific branch into view.
    var representedFolderID: UUID?
    var representedDocumentID: UUID?
    /// Whether this row can currently receive a dragged page (used by the drop delegate).
    fileprivate(set) var isSelectableRow = false
    /// Called while a dragged page hovers this row, to tint it.
    var onDropHover: ((Bool) -> Void)?
    /// Called when a dragged page is dropped on this notebook row.
    var onDropDocument: ((UUID) -> Void)?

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
        // V200 (#22): notebook rows accept a page dragged out of the summary preview.
        addInteraction(UIDropInteraction(delegate: self))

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

        // V200 (#22): Blattwerk arrow like the pages sidebar, not an SF Symbol.
        chevronButton.setImage(Self.blattwerkChevron(dark: false), for: .normal)
        chevronButton.tintColor = AppTheme.muted
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (row: Self, traits: UITraitCollection) in
            row.chevronButton.setImage(Self.blattwerkChevron(dark: traits.userInterfaceStyle == .dark),
                                       for: .normal)
        }
        chevronButton.addTarget(self, action: #selector(chevronTapped), for: .touchUpInside)
        addSubview(chevronButton)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configureRoot(title: String, selectable: Bool, selected: Bool, badgeText: String?) {
        isSelectableRow = selectable
        depth = 0
        showsIcon = false
        hasChevron = false
        representedFolderID = nil
        representedDocumentID = nil
        folderIcon.isHidden = true
        docThumbWrap.isHidden = true
        chevronButton.isHidden = true
        nameLabel.text = title
        nameLabel.font = AppTheme.futuraDemi(15.5)
        badgeLabel.text = badgeText
        badgeLabel.isHidden = badgeText == nil
        applySelectionStyle(selected: selected)
        setNeedsLayout()
    }

    func configureFolder(_ folder: HomeFolderItem, depth: Int, hasChildren: Bool,
                         expanded: Bool, selectable: Bool, selected: Bool, badgeText: String?) {
        self.depth = depth
        isSelectableRow = selectable
        showsIcon = true
        isFolderIcon = true
        hasChevron = hasChildren
        folderIcon.isHidden = false
        representedFolderID = folder.id
        representedDocumentID = nil
        folderIcon.colorHex = folder.colorHex
        folderIcon.iconName = folder.iconName
        docThumbWrap.isHidden = true
        nameLabel.text = folder.name
        nameLabel.font = selected ? AppTheme.futuraDemi(15) : AppTheme.futuraMedium(15)
        badgeLabel.text = badgeText
        badgeLabel.isHidden = badgeText == nil
        chevronButton.isHidden = !hasChildren
        chevronButton.transform = expanded ? CGAffineTransform(rotationAngle: .pi * 0.5) : .identity
        applySelectionStyle(selected: selected)
        setNeedsLayout()
    }

    func configureDocument(_ doc: HomeDocumentItem, depth: Int, selectable: Bool,
                           selected: Bool, badgeText: String?) {
        self.depth = depth
        isSelectableRow = selectable
        showsIcon = true
        isFolderIcon = false
        hasChevron = false
        folderIcon.isHidden = true
        representedFolderID = nil
        representedDocumentID = doc.id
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
        applySelectionStyle(selected: selected)
        setNeedsLayout()
    }

    private func applySelectionStyle(selected: Bool) {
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
        }
    }

    /// V203 (#22): chevron flip helpers — prepare sets the opposite rotation so the
    /// expand/collapse animation turns the arrow while the heights change.
    func prepareChevronFlip(toExpanded: Bool) {
        chevronButton.transform = toExpanded ? .identity : CGAffineTransform(rotationAngle: .pi * 0.5)
    }

    func finishChevronFlip(toExpanded: Bool) {
        chevronButton.transform = toExpanded ? CGAffineTransform(rotationAngle: .pi * 0.5) : .identity
    }

    override var isHighlighted: Bool {
        didSet {
            guard !isSelectedRow else { return }
            backgroundColor = isHighlighted ? AppTheme.ink.withAlphaComponent(0.06) : .clear
        }
    }

    /// V200 (#22): rows that can receive a dragged page glow while the page hovers them.
    func setDropHighlight(_ on: Bool) {
        guard !isSelectedRow else { return }
        backgroundColor = on ? AppTheme.penSelection.withAlphaComponent(0.14) : .clear
        layer.borderWidth = on ? 1.4 : 0
        layer.borderColor = on ? AppTheme.penSelection.cgColor : nil
    }

    @objc private func rowTapped() { onTapRow?() }
    /// V200 (#22): crisp thin Blattwerk-style chevron, identical to the pages sidebar arrow.
    private static func blattwerkChevron(dark: Bool) -> UIImage {
        let size = CGSize(width: 14, height: 14)
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let color = dark ? UIColor(white: 0.86, alpha: 1) : UIColor(white: 0.25, alpha: 1)
            cg.setStrokeColor(color.cgColor)
            cg.setLineWidth(1.9)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: CGPoint(x: 4.0, y: 2.6))
            cg.addLine(to: CGPoint(x: 10.2, y: 7.0))
            cg.addLine(to: CGPoint(x: 4.0, y: 11.4))
            cg.strokePath()
        }.withRenderingMode(.alwaysOriginal)
    }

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

// MARK: - V200 (#22): drag a page onto a notebook row

extension HomeMoveModalOverlay: UIDragInteractionDelegate {
    func dragInteraction(_ interaction: UIDragInteraction,
                         itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return [makePageDragItem()]
    }

    func dragInteraction(_ interaction: UIDragInteraction,
                         previewForLifting item: UIDragItem,
                         session: UIDragSession) -> UITargetedDragPreview? {
        previewForPageDrag()
    }
}

extension MoveTreeRowControl: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        representedDocumentID != nil && isSelectableRow && session.canLoadObjects(ofClass: NSString.self)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        let inside = bounds.contains(session.location(in: self))
        onDropHover?(inside)
        return UIDropProposal(operation: inside ? .copy : .cancel)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        onDropHover?(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        onDropHover?(false)
    }

    // UIKit's `performDrop` returns nothing — `canHandle`/`sessionDidUpdate` already gate the drop.
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        guard let did = representedDocumentID, isSelectableRow else { return }
        onDropHover?(false)
        onDropDocument?(did)
    }
}
