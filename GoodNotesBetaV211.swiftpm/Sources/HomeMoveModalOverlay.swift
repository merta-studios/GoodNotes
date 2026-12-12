import UIKit

// MARK: - V191 (#14) / V198 (#6): Collapsible Tree "Bewegen" (Move) Modal — full V198 rework

final class HomeMoveModalOverlay: UIView {
    enum Mode {
        /// Moving 1 or more pages out of `sourceDocumentID` into another notebook.
        /// Only notebooks (excluding `sourceDocumentID`) are selectable.
        case pages(sourceDocumentID: UUID, pageCount: Int, previewImage: UIImage?)

        /// Moving 1 or more folders and/or notebooks into a destination folder (or root `nil`).
        case libraryItems(folderIDs: Set<UUID>, documentIDs: Set<UUID>)
    }

    /// Called when moving library items into a destination folder (`nil` == root "Dokumente").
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

    // Top selection summary — V198 (#6c): only the thing itself (title + preview), NO
    // description text like "Zielordner auswählen".
    private let summaryBox = UIView()
    private let previewStackWrap = UIView()
    private let stackShadow2 = UIView()
    private let stackShadow1 = UIView()
    private let previewCard = UIView()
    private let previewImageView = UIImageView()
    private let previewFolderGraphic = HomeFolderGraphicView()
    private let summaryTitleLabel = UILabel()
    /// V204 (#3c): bei GENAU EINER Auswahl zeigt die Kopfzeile Art + grauen Namen
    /// (z. B. „Seite" + grau „Seite 5" bzw. „Notizbuch" + grau „Unbenanntes Notizbuch").
    // V205 (#3c): der Name wird NACH `init(mode:)` gesetzt — ohne didSet blieb die
    // Zusammenfassung bei „1 Seite"/„1 Ordner" stehen („oben rechts … zeigen, wie der Name lautet").
    var singleItemName: String? {
        didSet {
            if oldValue != singleItemName {
                configureSummary()
                setNeedsLayout()
            }
        }
    }
    private let summaryDivider = UIView()

    // Collapsible tree list
    // V202 (#5a): a plain UIScrollView never cancels UIControl tracking, so every drag on a
    /// row turned into a tap instead of scrolling ("Scrollbewegung wird als Klick
    /// interpretiert"). This subclass hands drags back to the scroll view for row controls.
    private let treeScroll = MoveTreeScrollView()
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

    private typealias RowKey = HomeMoveModalOverlayRowKeyBox.Key

    private struct TreeNode {
        enum Kind {
            case rootDokumente
            case folder(HomeFolderItem)
            case document(HomeDocumentItem)
        }
        let key: RowKey
        let kind: Kind
        let depth: Int
        let hasChildren: Bool
        let isExpanded: Bool
        /// V198 (#6d): "passt rein" → green selectable; otherwise only a gray click effect.
        let fits: Bool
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

        // V207 (#2): Home-Stil — LINKS ECKIG, rechts abgerundet (wie die Home-Kacheln).
        previewCard.backgroundColor = .white
        previewCard.layer.cornerRadius = 8.5
        previewCard.layer.cornerCurve = .continuous
        previewCard.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        previewCard.layer.shadowColor = UIColor.black.cgColor
        previewCard.layer.shadowOpacity = 0.16
        previewCard.layer.shadowRadius = 6
        previewCard.layer.shadowOffset = CGSize(width: 0, height: 3)
        previewStackWrap.addSubview(previewCard)

        // V208 (#2): EXAKT wie im Home-Bildschirm — `scaleAspectFill` + rechts abgerundet.
        // Mit `scaleAspectFit` zeigte die Vorschau die Ecken der Umschlag-Graphik oben links
        // rund („hat die Vorschau oben links abgerundete Ecken, darf nicht").
        previewImageView.contentMode = .scaleAspectFill
        previewImageView.layer.cornerRadius = 8.5
        previewImageView.layer.cornerCurve = .continuous
        previewImageView.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        previewImageView.clipsToBounds = true
        previewCard.addSubview(previewImageView)

        previewFolderGraphic.isHidden = true
        previewStackWrap.addSubview(previewFolderGraphic)

        summaryTitleLabel.font = AppTheme.futuraDemi(16)
        summaryTitleLabel.textColor = AppTheme.ink
        summaryBox.addSubview(summaryTitleLabel)

        summaryDivider.backgroundColor = AppTheme.border
        summaryBox.addSubview(summaryDivider)

        treeScroll.backgroundColor = AppTheme.surface
        treeScroll.showsHorizontalScrollIndicator = false
        // V200 (#7c): rows must react instantly across the FULL row width — the default
        // delayed touches made quick taps (especially on the right side) miss entirely.
        // V201 (#5a): `canCancelContentTouches = false` broke SCROLLING inside the tree
        // ("Das Scrollen innerhalb des Fensters 'Bewegen' ist nicht mehr möglich") — a drag
        // could never cancel into the scroll view. Instant taps + normal scroll cancellation.
        treeScroll.delaysContentTouches = false
        treeScroll.canCancelContentTouches = true
        treeScroll.alwaysBounceVertical = true
        // V202 (#5a): scrolling must work no matter what — never let insets or a stray
        // disablement eat the pan ("scrollen geht immer noch nicht").
        treeScroll.isScrollEnabled = true
        treeScroll.contentInsetAdjustmentBehavior = .never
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
            if count == 1, let name = singleItemName {
                summaryTitleLabel.attributedText = Self.singleSelectionCaption(kind: "Seite", name: name)
            } else {
                summaryTitleLabel.text = count == 1 ? "1 Seite" : "\(count) Seiten"
            }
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
                if fc == 1, let name = singleItemName {
                    summaryTitleLabel.attributedText = Self.singleSelectionCaption(kind: "Ordner", name: name)
                } else {
                    summaryTitleLabel.text = fc == 1 ? "1 Ordner" : "\(fc) Ordner"
                }
            } else if dc > 0 && fc == 0 {
                if dc == 1, let name = singleItemName {
                    summaryTitleLabel.attributedText = Self.singleSelectionCaption(kind: "Notizbuch", name: name)
                } else {
                    summaryTitleLabel.text = dc == 1 ? "1 Notizbuch" : "\(dc) Notizbücher"
                }
            } else {
                summaryTitleLabel.text = "\(total) Elemente"
            }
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

    /// V198 (#6d/#6e): "passt rein" — a folder target fits unless it would create a cycle
    /// (the target IS one of the moving folders or sits inside one) or everything already
    /// lives directly in it. Subfolders are ALWAYS valid targets otherwise (the old
    /// `canMoveFolder` same-parent rule disabled whole rows and blocked multi-selections).
    private func fitsFolderTarget(_ targetFolderID: UUID?) -> Bool {
        switch mode {
        case .pages:
            return false
        case .libraryItems(let fIDs, _):
            for fid in fIDs {
                if let f = HomeFolderStore.shared.folder(withID: fid) {
                    if targetFolderID == f.id { return false }
                    var cursor = targetFolderID
                    var guardSteps = 256
                    while let cid = cursor, guardSteps > 0 {
                        guardSteps -= 1
                        if cid == f.id { return false }
                        cursor = HomeFolderStore.shared.folder(withID: cid)?.parentID
                    }
                }
            }
            return !allItemsAlreadyDirectlyIn(targetFolderID)
        }
    }

    private func buildFlattenedNodes() -> [TreeNode] {
        var nodes: [TreeNode] = []
        let includeDocs: Bool

        switch mode {
        case .pages:
            includeDocs = true
        case .libraryItems:
            includeDocs = true
        }

        // Root "Dokumente": NO icon, ALWAYS expanded!
        nodes.append(TreeNode(
            key: .root,
            kind: .rootDokumente,
            depth: 0,
            hasChildren: false,
            isExpanded: true,
            fits: fitsFolderTarget(nil)
        ))

        appendChildren(of: nil, depth: 1, includeDocs: includeDocs, into: &nodes)
        return nodes
    }

    private func appendChildren(of parentID: UUID?, depth: Int, includeDocs: Bool, into nodes: inout [TreeNode]) {
        let childFolders = HomeFolderStore.shared.folders(in: parentID, sortedBy: .alphabet)
        // V200 (#7f): documents sorted by LAST MODIFIED (newest first).
        let childDocs = includeDocs
            ? DocumentLibraryStore.shared.activeDocuments(in: parentID)
                .sorted { $0.updatedAt > $1.updatedAt }
            : []

        for folder in childFolders {
            let subFolders = HomeFolderStore.shared.folders(in: folder.id, sortedBy: .alphabet)
            let subDocs = includeDocs ? DocumentLibraryStore.shared.activeDocuments(in: folder.id) : []
            let hasKids = !subFolders.isEmpty || !subDocs.isEmpty
            let expanded = hasKids && expandedFolderIDs.contains(folder.id)
            nodes.append(TreeNode(
                key: .folder(folder.id),
                kind: .folder(folder),
                depth: depth,
                hasChildren: hasKids,
                isExpanded: expanded,
                fits: fitsFolderTarget(folder.id)
            ))
            if expanded {
                appendChildren(of: folder.id, depth: depth + 1, includeDocs: includeDocs, into: &nodes)
            }
        }

        for doc in childDocs {
            let fits: Bool
            switch mode {
            case .pages(let srcID, _, _):
                fits = doc.id != srcID
            case .libraryItems:
                fits = false // only folders can receive folders/notebooks
            }
            nodes.append(TreeNode(
                key: .document(doc.id),
                kind: .document(doc),
                depth: depth,
                hasChildren: false,
                isExpanded: false,
                fits: fits
            ))
        }
    }

    // MARK: - Rows (V198 #6f: per-row height animations, nothing else re-flows)

    private func makeRow(for node: TreeNode) -> MoveTreeRowControl {
        let row = MoveTreeRowControl()
        row.onTapRow = { [weak self] in
            self?.handleRowTap(node)
        }
        treeScroll.addSubview(row)
        return row
    }

    private func reconfigureRow(_ row: MoveTreeRowControl, for node: TreeNode) {
        switch node.kind {
        case .rootDokumente:
            row.configureRoot(title: "Dokumente", fits: node.fits,
                              selected: selection == .rootFolder)
        case .folder(let folder):
            row.configureFolder(
                folder,
                depth: node.depth,
                hasChildren: node.hasChildren,
                expanded: node.isExpanded,
                fits: node.fits,
                selected: selection == .folder(folder.id)
            )
        case .document(let doc):
            row.configureDocument(
                doc,
                depth: node.depth,
                fits: node.fits,
                selected: selection == .document(doc.id)
            )
        }
        // V201 (#5d): the SOURCE of the move (the page's own notebook, or the moved
        // folders/documents themselves) is shown TRANSPARENT and is not clickable at all
        // ("man muss die Quelle transparent zeigen, nicht klickbar") — no grey tap flash.
        row.setGhosted(isSourceNode(node))
    }

    /// V201 (#5d): true for rows that ARE the move's source and therefore never a target.
    private func isSourceNode(_ node: TreeNode) -> Bool {
        switch mode {
        case .pages(let srcID, _, _):
            if case .document(let doc) = node.kind { return doc.id == srcID }
            return false
        case .libraryItems(let folderIDs, let docIDs):
            switch node.kind {
            case .folder(let folder): return folderIDs.contains(folder.id)
            case .document(let doc): return docIDs.contains(doc.id)
            case .rootDokumente: return false
            }
        }
    }

    /// V198 (#6d/#6g): row click — fitting → green selection (+ folders toggle expand/collapse
    /// SIMULTANEOUSLY); not fitting → gray click effect only (folders still toggle, the arrow
    /// itself is display-only).
    private func handleRowTap(_ node: TreeNode) {
        switch node.kind {
        case .rootDokumente:
            if node.fits {
                selection = .rootFolder
                rebuildTreeRows(animated: true)
                UISelectionFeedbackGenerator().selectionChanged()
            } else {
                rowControls.first(where: { $0.rowKey == node.key })?.flashNonFitting()
            }
        case .folder(let folder):
            if node.fits {
                selection = .folder(folder.id)
            }
            if node.hasChildren {
                // Selection is set first — the expand rebuild already carries the green state.
                toggleExpand(folder.id)
            } else if node.fits {
                rebuildTreeRows(animated: true)
            }
            if node.fits {
                UISelectionFeedbackGenerator().selectionChanged()
            } else {
                rowControls.first(where: { $0.rowKey == node.key })?.flashNonFitting()
            }
        case .document(let doc):
            if node.fits {
                selection = .document(doc.id)
                rebuildTreeRows(animated: true)
                UISelectionFeedbackGenerator().selectionChanged()
            } else {
                rowControls.first(where: { $0.rowKey == node.key })?.flashNonFitting()
            }
        }
    }

    /// V204 (#3c): Art links (dunkel) + grauer Name rechts daneben – nur bei Einzelauswahl.
    private static func singleSelectionCaption(kind: String, name: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: kind, attributes: [
            .font: AppTheme.futuraDemi(16),
            .foregroundColor: AppTheme.ink
        ])
        result.append(NSAttributedString(string: "   " + name, attributes: [
            .font: AppTheme.futuraMedium(15),
            .foregroundColor: UIColor.secondaryLabel
        ]))
        return result
    }

    private func rebuildTreeRows(animated: Bool) {
        let nodes = buildFlattenedNodes()
        let oldByKey = Dictionary(uniqueKeysWithValues: rowControls.map { ($0.rowKey, $0) })
        let newKeySet = Set(nodes.map(\.key))
        let removedRows = rowControls.filter { !newKeySet.contains($0.rowKey) }

        var merged: [MoveTreeRowControl] = []
        var insertedRows: [MoveTreeRowControl] = []
        for node in nodes {
            let row: MoveTreeRowControl
            if let existing = oldByKey[node.key] {
                row = existing
                reconfigureRow(row, for: node)
            } else {
                row = makeRow(for: node)
                row.rowKey = node.key
                reconfigureRow(row, for: node)
                insertedRows.append(row)
            }
            merged.append(row)
        }
        rowControls = merged

        guard animated, !insertedRows.isEmpty || !removedRows.isEmpty else {
            removedRows.forEach { $0.removeFromSuperview() }
            layoutTreeRows(collapsed: [])
            return
        }

        // V200 (#7b): remember where the kept rows currently sit. The old code laid them
        // straight into their FINAL positions before animating — so COLLAPSING a folder
        // snapped shut without animation (only opening animated).
        var oldFrames: [ObjectIdentifier: CGRect] = [:]
        for row in rowControls { oldFrames[ObjectIdentifier(row)] = row.frame }
        // V204 (#3b): die alte Scroll-Höhe überdauert die ganze Animation — ohne sie clamped
        // UIScrollView den Offset beim Einklappen sofort nach oben („Inhalte springen nach
        // oben und gleiten dann zu"). Das Aufklappen hatte den Sprung nie, deshalb ist das
        // Einklappen jetzt EXAKT rückwärts: nur Höhen-/Positions-Glide, Abschluss danach.
        let oldContentHeight = treeScroll.contentSize.height
        let insertedSet = Set(insertedRows.map { ObjectIdentifier($0) })
        for row in insertedRows { row.alpha = 0 }
        // Start state: inserted rows collapse to zero height at their final slot (rows below
        // keep their old y — the collapsed rows contribute NO height and NO gap).
        layoutTreeRows(collapsed: insertedSet, keepContentHeight: oldContentHeight)
        for row in rowControls {
            // V202 (#5c): an INSERTED row must start collapsed (h=0) at its FINAL slot so the
            // size animation unfolds it in place — restoring its pre-create .zero frame made
            // rows fly in from the top-left corner ("ohne dass alles perfekt durch seine
            // Größen-Animation auftaucht").
            if insertedSet.contains(ObjectIdentifier(row)) { continue }
            if let old = oldFrames[ObjectIdentifier(row)] { row.frame = old }
        }
        // V199 (#6a): rows GLIDE smaller (height collapse carries the animation, rows below
        // slide up in the same motion) — the old version faded alpha to 0 ("einfach ausgeblendet").
        UIView.animate(withDuration: 0.32, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
            // V202 (#5d): the ghosted SOURCE row keeps its transparency (0.38) through the
            // animation — animating every inserted row to alpha 1 un-ghosted the source
            // whenever its folder was folded and re-opened.
            for row in insertedRows { row.alpha = row.isGhostedRow ? 0.38 : 1 }
            for row in removedRows {
                var f = row.frame
                f.size.height = 0
                row.frame = f
            }
            self.layoutTreeRows(collapsed: [], keepContentHeight: oldContentHeight)
        } completion: { _ in
            removedRows.forEach { $0.removeFromSuperview() }
            self.layoutTreeRows(collapsed: [])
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

    /// V203 (#5a): THE unified centered window animation — pure opacity fade, no scale
    /// transform (exactly like "Mehr Vorlagen"/Create-Windows: "falsche Ein-/Ausblend-
    /// Animation → die gleiche wie alle anderen Fenster").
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

    /// V203 (#5a): mirror close — the same unified fade every other window uses.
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

    // MARK: - Layout (V198 #6b: typical window size, not the small square)

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let panelW = min(bounds.width - 36, 660)
        let panelH = min(bounds.height - 44, 620)
        panel.frame = CGRect(
            x: round((bounds.width - panelW) * 0.5),
            y: round((bounds.height - panelH) * 0.5),
            width: panelW, height: panelH
        )

        let headerH: CGFloat = 56
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        let btnSide: CGFloat = 36
        closeButton.frame = CGRect(x: panelW - 14 - btnSide, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 56, y: 0, width: panelW - 112, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: panelW, height: 0.6)

        // V198 (#6c): compact summary — just the thing itself (title + preview), no description.
        let summaryH: CGFloat = 62
        summaryBox.frame = CGRect(x: 0, y: headerH, width: panelW, height: summaryH)
        summaryDivider.frame = CGRect(x: 0, y: summaryH - 0.6, width: panelW, height: 0.6)

        // V206 (#2): korrektes Seitenverhältnis A4 (1:1,414) — vorher 38×44 (0,86) wurde
        // das Cover falsch beschnitten („generell nicht im richtigen Seitenverhältnis").
        let prevH: CGFloat = 48
        let prevW: CGFloat = 34
        previewStackWrap.frame = CGRect(x: 20, y: (summaryH - prevH) * 0.5, width: prevW + 10, height: prevH)
        previewCard.frame = CGRect(x: 0, y: 2, width: prevW - 2, height: prevH - 4)
        previewImageView.frame = previewCard.bounds
        previewCard.layer.shadowPath = UIBezierPath(roundedRect: previewCard.bounds, cornerRadius: 8.5).cgPath
        stackShadow1.frame = previewCard.frame.offsetBy(dx: 4, dy: -2)
        stackShadow2.frame = previewCard.frame.offsetBy(dx: 8, dy: -4)
        previewFolderGraphic.frame = CGRect(x: -2, y: 6, width: prevW + 8, height: prevH - 12)

        let tx = previewStackWrap.frame.maxX + 14
        summaryTitleLabel.frame = CGRect(x: tx, y: 0, width: panelW - tx - 18, height: summaryH)

        let footerH: CGFloat = 76
        footerDivider.frame = CGRect(x: 0, y: panelH - footerH, width: panelW, height: 0.6)
        moveButton.frame = CGRect(x: 20, y: panelH - footerH + 14, width: panelW - 40, height: 48)

        let listTop = summaryBox.frame.maxY
        treeScroll.frame = CGRect(x: 0, y: listTop, width: panelW, height: max(40, panelH - footerH - listTop))
        layoutTreeRows(collapsed: [])
    }

    private func layoutTreeRows(collapsed: Set<ObjectIdentifier>, keepContentHeight: CGFloat? = nil) {
        let w = treeScroll.bounds.width
        let rowH: CGFloat = 46
        var y: CGFloat = 8
        for row in rowControls {
            if collapsed.contains(ObjectIdentifier(row)) {
                // Collapsed rows contribute NO height and NO gap — rows below keep their old y.
                row.frame = CGRect(x: 12, y: y, width: max(80, w - 24), height: 0)
            } else {
                row.frame = CGRect(x: 12, y: y, width: max(80, w - 24), height: rowH)
                y += rowH + 2
            }
        }
        let contentH = y + 8
        if let keepContentHeight {
            // V204 (#3b): während EINER Animation bleibt die Scroll-Höhe auf dem alten Wert
            // stehen (kein Offset-Clamp = kein „Inhalte springen nach oben"). Erst nach der
            // Animation wird finalisiert (genau rückwärts zum Aufklappen).
            treeScroll.contentSize = CGSize(width: w, height: max(contentH, keepContentHeight))
            return
        }
        treeScroll.contentSize = CGSize(width: w, height: contentH)
        // V202 (#5a): after collapsing, the offset must never stay beyond the content.
        let maxOffsetY = max(-treeScroll.adjustedContentInset.top,
            contentH - treeScroll.bounds.height + treeScroll.adjustedContentInset.bottom)
        if treeScroll.contentOffset.y > maxOffsetY + 0.5 {
            treeScroll.contentOffset = CGPoint(x: treeScroll.contentOffset.x, y: maxOffsetY)
        }
    }
}

// MARK: - Row control (V198: NO badges/labels on the right, chevron = pure indicator)

final class MoveTreeRowControl: UIControl {
    var onTapRow: (() -> Void)?

    var rowKey: HomeMoveModalOverlayRowKeyBox.Key = .root

    private var depth: Int = 0
    private var showsIcon: Bool = true
    private var isFolderIcon: Bool = false
    private var hasChevron: Bool = false
    private var isSelectedRow: Bool = false
    /// V201 (#5b): the root "Dokumente" row carries a slightly LARGER file icon on its
    /// white box ("genau wie beim Datei-Icon").
    private var isRootRow: Bool = false

    private let folderIcon = HomeFolderGraphicView()
    private let docThumbWrap = UIView()
    private let docThumbView = UIImageView()
    private let nameLabel = UILabel()
    private let chevronView = UIImageView()
    private let checkView = UIImageView()
    private let flashView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 13
        layer.cornerCurve = .continuous
        // V205 (#3b): der KLICK-EFFEKT (Hintergrund/Blitz) behält die linken Rundungen —
        // nur die NOTIZBUCH-Darstellung (Thumbnail) darin ist links eckig (siehe docThumb).
        clipsToBounds = true // V198 (#6f): rows collapse via height animation
        addTarget(self, action: #selector(rowTapped), for: .touchUpInside)

        folderIcon.isUserInteractionEnabled = false
        addSubview(folderIcon)

        docThumbWrap.isUserInteractionEnabled = false
        docThumbWrap.backgroundColor = .white
        docThumbWrap.layer.cornerRadius = 4
        docThumbWrap.layer.cornerCurve = .continuous
        // V205 (#3b): die NOTIZBÜCHER-Darstellung links eckig (nur rechts abgerundet).
        docThumbWrap.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        docThumbWrap.layer.borderWidth = 0.6
        docThumbWrap.layer.borderColor = UIColor.black.withAlphaComponent(0.16).cgColor
        addSubview(docThumbWrap)

        docThumbView.contentMode = .scaleAspectFill
        docThumbView.layer.cornerRadius = 4
        docThumbView.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        docThumbView.clipsToBounds = true
        docThumbWrap.addSubview(docThumbView)

        nameLabel.font = AppTheme.futuraMedium(15)
        nameLabel.textColor = AppTheme.ink
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        addSubview(nameLabel)

        // V198 (#6g/#6h): the chevron is a PURE open/closed indicator — not tappable, no
        // badges/labels to its right ("Eigener Ordner" etc. are gone).
        chevronView.image = UIImage(systemName: "chevron.right",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold))
        chevronView.tintColor = .secondaryLabel
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)

        checkView.image = UIImage(systemName: "checkmark.circle.fill",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold))
        checkView.tintColor = AppTheme.penSelection
        checkView.contentMode = .scaleAspectFit
        checkView.isUserInteractionEnabled = false
        checkView.isHidden = true
        addSubview(checkView)

        // V198 (#6d): gray click effect for non-fitting targets.
        flashView.backgroundColor = UIColor.black.withAlphaComponent(0.10)
        flashView.isUserInteractionEnabled = false
        flashView.alpha = 0
        addSubview(flashView)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// V201 (#5d) / V202 (#5d): transparent, completely non-interactive presentation for
    /// move sources. `isGhostedRow` is remembered so rebuild animations never un-ghost it.
    private(set) var isGhostedRow = false
    func setGhosted(_ ghosted: Bool) {
        isGhostedRow = ghosted
        alpha = ghosted ? 0.38 : 1.0
        isUserInteractionEnabled = !ghosted
    }

    private var trackingStart: CGPoint = .zero
    private var dragDidCancelTap = false
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        trackingStart = touch.location(in: self)
        dragDidCancelTap = false
        return super.beginTracking(touch, with: event)
    }
    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let p = touch.location(in: self)
        if !dragDidCancelTap, abs(p.y - trackingStart.y) > 8 || abs(p.x - trackingStart.x) > 8 {
            // V202 (#5a): a real drag is NEVER a tap.
            dragDidCancelTap = true
            cancelTracking(with: event)
            return false
        }
        return super.continueTracking(touch, with: event)
    }

    func configureRoot(title: String, fits: Bool, selected: Bool) {
        depth = 0
        // V202 (#5b): the root "Dokumente" icon has NO white background box any more
        // ("keine weiße Hintergrund-Box haben, sondern generell größer") — just the
        // icon itself, larger than the document thumbs.
        showsIcon = true
        isFolderIcon = false
        isRootRow = true
        hasChevron = false
        folderIcon.isHidden = true
        docThumbWrap.isHidden = false
        docThumbWrap.backgroundColor = .clear
        docThumbWrap.layer.borderWidth = 0
        docThumbWrap.layer.borderColor = nil
        docThumbView.contentMode = .scaleAspectFit
        docThumbView.image = UIImage(named: "B01NotizbuchColor", in: .module,
                                     compatibleWith: nil)?.withRenderingMode(.alwaysOriginal)
        chevronView.isHidden = true
        nameLabel.text = title
        nameLabel.font = AppTheme.futuraDemi(15.5)
        applySelectionStyle(selected: selected)
        setNeedsLayout()
    }

    func configureFolder(_ folder: HomeFolderItem, depth: Int, hasChildren: Bool,
                         expanded: Bool, fits: Bool, selected: Bool) {
        self.depth = depth
        showsIcon = true
        isFolderIcon = true
        isRootRow = false
        hasChevron = hasChildren
        folderIcon.isHidden = false
        folderIcon.colorHex = folder.colorHex
        folderIcon.iconName = folder.iconName
        docThumbWrap.isHidden = true
        nameLabel.text = folder.name
        nameLabel.font = selected ? AppTheme.futuraDemi(15) : AppTheme.futuraMedium(15)
        chevronView.isHidden = !hasChildren
        // V199 (#6b): the arrow ROTATES (→ ⟳ 90°) instead of jumping between symbols.
        let targetTransform = expanded ? CGAffineTransform(rotationAngle: .pi * 0.5) : .identity
        if chevronView.transform != targetTransform {
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut],
                           animations: { self.chevronView.transform = targetTransform })
        }
        applySelectionStyle(selected: selected)
        setNeedsLayout()
    }

    func configureDocument(_ doc: HomeDocumentItem, depth: Int, fits: Bool, selected: Bool) {
        self.depth = depth
        showsIcon = true
        isFolderIcon = false
        isRootRow = false
        hasChevron = false
        folderIcon.isHidden = true
        docThumbWrap.isHidden = false
        docThumbView.contentMode = .scaleAspectFill
        chevronView.isHidden = true
        nameLabel.text = doc.name
        nameLabel.font = selected ? AppTheme.futuraDemi(15) : AppTheme.futuraMedium(15)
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

    /// V198 (#6d): NOTHING is grayed out — every row renders at full strength; selection is
    /// the green state, non-fitting taps only flash gray.
    private func applySelectionStyle(selected: Bool) {
        isSelectedRow = selected
        // V199 (#6c): NO checkmark in the move window — the green highlight IS the marker.
        checkView.isHidden = true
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
            alpha = 1.0
        }
    }

    /// V198 (#6d): quick gray click flash for targets that don't fit.
    func flashNonFitting() {
        flashView.alpha = 1
        UIView.animate(withDuration: 0.10, delay: 0.10,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.flashView.alpha = 0
        }
    }

    override var isHighlighted: Bool {
        didSet {
            // V200 (#7d): SMOOTH grey press on EVERY row (was instant on/instant off = the
            // 1 ms flicker). The press shows on normal clicks too (delaysContentTouches off).
            guard !isSelectedRow else { return }
            let target: UIColor = isHighlighted ? AppTheme.ink.withAlphaComponent(0.11) : .clear
            UIView.animate(withDuration: isHighlighted ? 0.10 : 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.backgroundColor = target
            }
        }
    }

    @objc private func rowTapped() { onTapRow?() }

    override func layoutSubviews() {
        super.layoutSubviews()
        flashView.frame = bounds
        // V205 (#3a): der Inhalt wird IMMER aus der RUHEHÖHE (46 pt) positioniert, nie aus
        // bounds.height. Während der Höhen-Animation (Einklappen) schrumpft die Zeile von
        // unten her um den Inhalt herum — exakt das Aufklappen rückwärts. Vorher zentrierte
        // `(h - iconH) * 0.5` den Inhalt mit und ließ ihn „dünn/halb" werden und springen.
        let h: CGFloat = 46
        let indent: CGFloat = 12 + CGFloat(min(6, depth)) * 20
        var x = indent
        if showsIcon {
            if isFolderIcon {
                folderIcon.frame = CGRect(x: x, y: (h - 24) * 0.5, width: 28, height: 24)
            } else {
                // V202 (#5b): the root icon is simply LARGER (no white box behind it).
                let iconW: CGFloat = isRootRow ? 31 : 22
                let iconH: CGFloat = isRootRow ? 39 : 28
                docThumbWrap.frame = CGRect(x: x + (38 - 6 - iconW) * 0.5,
                                            y: (h - iconH) * 0.5, width: iconW, height: iconH)
                docThumbView.frame = docThumbWrap.bounds
            }
            x += 38
        }
        var rightX = bounds.width - 8
        if hasChevron {
            chevronView.frame = CGRect(x: rightX - 22, y: (h - 22) * 0.5, width: 22, height: 22)
            rightX = chevronView.frame.minX - 2
        }
        if isSelectedRow {
            checkView.frame = CGRect(x: rightX - 22, y: (h - 22) * 0.5, width: 22, height: 22)
            rightX = checkView.frame.minX - 6
        }
        nameLabel.frame = CGRect(x: x, y: 0, width: max(40, rightX - x), height: h)
    }
}

/// V202 (#5a): tree scroll view that may cancel row-control touches for scrolling
/// (same pattern as `ButtonScrollView`/`ColorScrollView`).
// V211 (#3): `internal` — wird auch vom Import-Fenster genutzt (Scrollen auf
/// UIControl-Zeilen: `touchesShouldCancel` = true, sonst frisst die Zeile die Geste).
final class MoveTreeScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is UIControl { return true }
        return super.touchesShouldCancel(in: view)
    }
}

enum HomeMoveModalOverlayRowKeyBox {
    /// Row identity for the diff-based height animations (V198 #6f).
    enum Key: Hashable {
        case root
        case folder(UUID)
        case document(UUID)
    }
}
