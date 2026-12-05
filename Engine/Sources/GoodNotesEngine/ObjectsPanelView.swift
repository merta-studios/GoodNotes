import UIKit

/// V98 (#13): Main "Objekte" browser view hosted inside `preparedPanel` when the Objekte
/// tool is active. Features left-aligned category name, 3-column transparency-checkerboard
/// square grid (zero inner shadow) with hover animations & long-press drag reorder,
/// directional slide animations between categories, and a bottom gray horizontally-scrollable
/// bar of white rounded-square category tiles (pinned clock tile "Zuletzt" first).
public final class ObjectsBrowserView: UIView {
    public enum ActiveCategory: Equatable {
        case recent
        case category(UUID)
    }

    public var onSelectObject: ((SavedObject) -> Void)?
    public var onInteractionFeedback: ((UIView, Bool) -> Void)?

    public private(set) var activeCategory: ActiveCategory = .recent

    private let headerDivider = UIView()
    private let pageClipView = UIView()
    private var currentPageView = ObjectsCategoryPageView(frame: .zero)

    private let bottomBar = UIView()
    private let bottomBarDivider = UIView()
    private let categoryScroll = UIScrollView()
    private var categoryButtons: [CategoryTileButton] = []

    // Floating red delete drop target revealed ONLY while long-press dragging an object.
    private let dragDeleteZone = UIView()
    private let dragDeleteIcon = UIImageView()
    private let dragDeleteLabel = UILabel()
    private var isDragDeleteHighlighted = false

    private var dragSnapshot: UIView?
    private var dragSourceIndex: Int?
    private var dragCurrentIndex: Int?
    private var dragCategoryID: UUID?
    private var dragOriginalAlphaTile: UIView?
    private let hapticSelection = UISelectionFeedbackGenerator()
    private let hapticImpact = UIImpactFeedbackGenerator(style: .medium)
    private var canvasFeedbackStorage: UIFeedbackGenerator?

    @available(iOS 17.5, *)
    private var canvasFeedback: UICanvasFeedbackGenerator {
        if let cached = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return cached }
        let gen = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = gen
        return gen
    }

    private func emitReorderHaptic(at point: CGPoint, impact: Bool = false) {
        if #available(iOS 17.5, *) {
            if impact {
                canvasFeedback.pathCompleted(at: point)
            } else {
                canvasFeedback.alignmentOccurred(at: point)
            }
            canvasFeedback.prepare()
        }
        if impact {
            hapticImpact.impactOccurred()
            hapticImpact.prepare()
        } else {
            hapticSelection.selectionChanged()
            hapticSelection.prepare()
        }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        headerDivider.backgroundColor = AppTheme.border
        addSubview(headerDivider)

        pageClipView.backgroundColor = .clear
        pageClipView.clipsToBounds = true
        addSubview(pageClipView)

        configurePageCallbacks(currentPageView)
        pageClipView.addSubview(currentPageView)

        // Bottom gray scrollable category bar (bottom corners match AccessoryBubble's 22 pt radius)
        bottomBar.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.16, alpha: 1)
                : UIColor(white: 0.93, alpha: 1)
        }
        bottomBar.layer.cornerRadius = 22
        bottomBar.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        bottomBar.clipsToBounds = true
        addSubview(bottomBar)

        bottomBarDivider.backgroundColor = AppTheme.border
        bottomBar.addSubview(bottomBarDivider)

        categoryScroll.backgroundColor = .clear
        categoryScroll.showsHorizontalScrollIndicator = false
        categoryScroll.alwaysBounceHorizontal = true
        categoryScroll.contentInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        bottomBar.addSubview(categoryScroll)

        // Floating delete drop-target pill shown only during object drag in regular categories
        dragDeleteZone.backgroundColor = UIColor.systemRed.withAlphaComponent(0.92)
        dragDeleteZone.layer.cornerRadius = 18
        dragDeleteZone.layer.cornerCurve = .continuous
        dragDeleteZone.alpha = 0
        dragDeleteZone.isHidden = true
        dragDeleteZone.isUserInteractionEnabled = false
        dragDeleteIcon.image = UIImage(systemName: "trash.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        dragDeleteIcon.tintColor = .white
        dragDeleteIcon.contentMode = .scaleAspectFit
        dragDeleteZone.addSubview(dragDeleteIcon)
        dragDeleteLabel.text = "Zum Löschen hier ablegen"
        dragDeleteLabel.font = AppTheme.futuraDemi(12.5)
        dragDeleteLabel.textColor = .white
        dragDeleteZone.addSubview(dragDeleteLabel)
        addSubview(dragDeleteZone)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreChanged),
            name: ObjectsLibraryStore.didChangeNotification,
            object: nil)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.headerDivider.backgroundColor = AppTheme.border
            self.bottomBarDivider.backgroundColor = AppTheme.border
            self.reloadCategoryStrip()
        }

        reloadAll(resetToRecent: true)
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Always opens on pinned "Zuletzt" when the Objekte window is opened.
    public func prepareForPresentation() {
        cancelActiveDrag()
        activeCategory = .recent
        reloadAll(resetToRecent: true)
        categoryScroll.setContentOffset(CGPoint(x: -categoryScroll.contentInset.left, y: 0), animated: false)
    }

    @objc private func handleStoreChanged() {
        guard dragSnapshot == nil else { return }
        // If active category was deleted, fall back cleanly to "Zuletzt".
        if case .category(let cid) = activeCategory,
           ObjectsLibraryStore.shared.category(withID: cid) == nil {
            activeCategory = .recent
        }
        reloadAll(resetToRecent: false)
    }

    private func reloadAll(resetToRecent: Bool) {
        if resetToRecent { activeCategory = .recent }
        reloadCategoryStrip()
        applyData(to: currentPageView, for: activeCategory)
        setNeedsLayout()
    }

    private func slotIndex(for target: ActiveCategory) -> Int {
        switch target {
        case .recent:
            return 0
        case .category(let id):
            if let idx = ObjectsLibraryStore.shared.categories.firstIndex(where: { $0.id == id }) {
                return idx + 1
            }
            return 0
        }
    }

    private func applyData(to pageView: ObjectsCategoryPageView, for target: ActiveCategory) {
        let store = ObjectsLibraryStore.shared
        switch target {
        case .recent:
            pageView.configure(
                categoryTitle: "Zuletzt",
                objects: store.recentObjects(),
                allowsReorder: false,
                emptyText: "Noch keine zuletzt verwendeten Objekte.\nTippe auf ein Objekt in einer Kategorie, um es einzufügen.")
        case .category(let id):
            if let cat = store.category(withID: id) {
                pageView.configure(
                    categoryTitle: cat.name,
                    objects: cat.objects,
                    allowsReorder: true,
                    emptyText: "Noch keine Objekte in dieser Kategorie.")
            } else {
                pageView.configure(
                    categoryTitle: "Zuletzt",
                    objects: store.recentObjects(),
                    allowsReorder: false,
                    emptyText: "Noch keine zuletzt verwendeten Objekte.")
            }
        }
    }

    private func configurePageCallbacks(_ pageView: ObjectsCategoryPageView) {
        pageView.onTapObject = { [weak self] object, sourceView, wasPencil in
            guard let self else { return }
            self.onInteractionFeedback?(sourceView, wasPencil)
            self.onSelectObject?(object)
        }
        pageView.onLongPressDrag = { [weak self] gesture, index, tileView in
            self?.handleTileDrag(gesture, sourceIndex: index, tileView: tileView)
        }
    }

    private func reloadCategoryStrip() {
        categoryButtons.forEach { $0.removeFromSuperview() }
        categoryButtons.removeAll()

        let store = ObjectsLibraryStore.shared
        // Slot 0: Pinned "Zuletzt" clock button
        let recentBtn = CategoryTileButton(frame: .zero)
        recentBtn.configureRecent(selected: activeCategory == .recent)
        recentBtn.accessibilityLabel = "Zuletzt"
        recentBtn.addAction(UIAction { [weak self, weak recentBtn] _ in
            guard let self, let recentBtn else { return }
            self.onInteractionFeedback?(recentBtn, recentBtn.wasPressedByPencil)
            self.switchToCategory(.recent)
        }, for: .touchUpInside)
        categoryScroll.addSubview(recentBtn)
        categoryButtons.append(recentBtn)

        // Slots 1..N: All regular categories with icon = first object
        for cat in store.categories {
            let btn = CategoryTileButton(frame: .zero)
            let firstThumb = cat.objects.first.flatMap { store.thumbnailImage(for: $0) }
            btn.configureCategory(thumbnail: firstThumb,
                                  selected: activeCategory == .category(cat.id))
            btn.accessibilityLabel = cat.name
            let catID = cat.id
            btn.addAction(UIAction { [weak self, weak btn] _ in
                guard let self, let btn else { return }
                self.onInteractionFeedback?(btn, btn.wasPressedByPencil)
                self.switchToCategory(.category(catID))
            }, for: .touchUpInside)
            categoryScroll.addSubview(btn)
            categoryButtons.append(btn)
        }
        layoutCategoryStrip()
    }

    private func switchToCategory(_ target: ActiveCategory) {
        guard target != activeCategory else { return }
        cancelActiveDrag()
        let oldSlot = slotIndex(for: activeCategory)
        let newSlot = slotIndex(for: target)
        let direction: CGFloat = newSlot > oldSlot ? 1 : -1

        activeCategory = target
        updateCategorySelectionHighlights(scrollToActive: true)

        let incoming = ObjectsCategoryPageView(frame: pageClipView.bounds)
        configurePageCallbacks(incoming)
        applyData(to: incoming, for: target)
        incoming.layoutIfNeeded()

        let shift = max(220, pageClipView.bounds.width) * direction
        let outgoing = currentPageView
        currentPageView = incoming
        pageClipView.addSubview(incoming)
        incoming.transform = CGAffineTransform(translationX: shift, y: 0)

        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
            outgoing.alpha = 0.25
            incoming.transform = .identity
        } completion: { _ in
            outgoing.removeFromSuperview()
        }
    }

    private func updateCategorySelectionHighlights(scrollToActive: Bool) {
        let store = ObjectsLibraryStore.shared
        for (idx, btn) in categoryButtons.enumerated() {
            if idx == 0 {
                btn.setSelected(activeCategory == .recent)
            } else if idx - 1 < store.categories.count {
                let cid = store.categories[idx - 1].id
                btn.setSelected(activeCategory == .category(cid))
            }
        }
        if scrollToActive {
            let activeIdx = slotIndex(for: activeCategory)
            if categoryButtons.indices.contains(activeIdx) {
                let targetFrame = categoryButtons[activeIdx].frame.insetBy(dx: -16, dy: 0)
                categoryScroll.scrollRectToVisible(targetFrame, animated: true)
            }
        }
    }

    // MARK: - Long-Press Drag Reorder & Optional Delete Drop

    private func handleTileDrag(_ gesture: UILongPressGestureRecognizer,
                                sourceIndex: Int,
                                tileView: UIView) {
        guard case .category(let catID) = activeCategory else { return }
        let locInSelf = gesture.location(in: self)

        switch gesture.state {
        case .began:
            cancelActiveDrag()
            emitReorderHaptic(at: locInSelf, impact: true)
            dragCategoryID = catID
            dragSourceIndex = sourceIndex
            dragCurrentIndex = sourceIndex
            dragOriginalAlphaTile = tileView

            let snap = tileView.snapshotView(afterScreenUpdates: false) ?? UIView(frame: tileView.bounds)
            snap.frame = tileView.convert(tileView.bounds, to: self)
            snap.layer.cornerRadius = 12
            snap.layer.shadowColor = UIColor.black.cgColor
            snap.layer.shadowOpacity = 0.24
            snap.layer.shadowRadius = 10
            snap.layer.shadowOffset = CGSize(width: 0, height: 5)
            snap.isUserInteractionEnabled = false
            addSubview(snap)
            dragSnapshot = snap
            tileView.alpha = 0.18

            // Reveal bottom delete drop pill softly
            dragDeleteZone.isHidden = false
            dragDeleteZone.alpha = 0
            dragDeleteZone.transform = CGAffineTransform(translationX: 0, y: 12)
            bringSubviewToFront(dragDeleteZone)
            bringSubviewToFront(snap)

            UIView.animate(withDuration: 0.18, delay: 0,
                           usingSpringWithDamping: 0.78, initialSpringVelocity: 0.3,
                           options: [.allowUserInteraction]) {
                snap.transform = CGAffineTransform(scaleX: 1.09, y: 1.09)
                snap.center = locInSelf
                self.dragDeleteZone.alpha = 1
                self.dragDeleteZone.transform = .identity
            }

        case .changed:
            guard let snap = dragSnapshot, let currentIdx = dragCurrentIndex else { return }
            snap.center = locInSelf

            let overDelete = dragDeleteZone.frame.insetBy(dx: -12, dy: -10).contains(locInSelf)
            if overDelete != isDragDeleteHighlighted {
                isDragDeleteHighlighted = overDelete
                emitReorderHaptic(at: locInSelf)
                UIView.animate(withDuration: 0.15) {
                    self.dragDeleteZone.transform = overDelete
                        ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
                    snap.alpha = overDelete ? 0.65 : 1.0
                }
            }

            if !overDelete {
                let locInGrid = gesture.location(in: currentPageView.gridScroll)
                if let hoveredIdx = currentPageView.tileIndex(atGridPoint: locInGrid),
                   hoveredIdx != currentIdx {
                    ObjectsLibraryStore.shared.moveObject(
                        inCategoryID: catID, from: currentIdx, to: hoveredIdx)
                    dragCurrentIndex = hoveredIdx
                    emitReorderHaptic(at: locInSelf)
                    if let updatedCat = ObjectsLibraryStore.shared.category(withID: catID) {
                        currentPageView.updateOrderAnimated(
                            objects: updatedCat.objects,
                            draggingIndex: hoveredIdx)
                        dragOriginalAlphaTile = currentPageView.tileView(at: hoveredIdx)
                    }
                    // Refresh category strip icon in case index 0 changed!
                    reloadCategoryStrip()
                }
            }

        case .ended, .cancelled, .failed:
            let overDelete = gesture.state == .ended &&
                dragDeleteZone.frame.insetBy(dx: -12, dy: -10).contains(locInSelf)
            let finalIdx = dragCurrentIndex
            let targetCatID = dragCategoryID
            let snap = dragSnapshot
            let origTile = dragOriginalAlphaTile

            dragSnapshot = nil
            dragSourceIndex = nil
            dragCurrentIndex = nil
            dragCategoryID = nil
            dragOriginalAlphaTile = nil
            isDragDeleteHighlighted = false

            UIView.animate(withDuration: 0.18, animations: {
                self.dragDeleteZone.alpha = 0
                self.dragDeleteZone.transform = CGAffineTransform(translationX: 0, y: 12)
            }, completion: { _ in
                self.dragDeleteZone.isHidden = true
                self.dragDeleteZone.transform = .identity
            })

            if overDelete, let cid = targetCatID, let idx = finalIdx,
               let cat = ObjectsLibraryStore.shared.category(withID: cid),
               cat.objects.indices.contains(idx) {
                let objID = cat.objects[idx].id
                emitReorderHaptic(at: locInSelf, impact: true)
                UIView.animate(withDuration: 0.18, animations: {
                    snap?.transform = CGAffineTransform(scaleX: 0.25, y: 0.25)
                    snap?.alpha = 0
                }, completion: { _ in
                    snap?.removeFromSuperview()
                    ObjectsLibraryStore.shared.deleteObject(objectID: objID, inCategoryID: cid)
                    self.reloadAll(resetToRecent: false)
                })
            } else {
                let destFrame = origTile.map { $0.convert($0.bounds, to: self) } ?? snap?.frame ?? .zero
                UIView.animate(withDuration: 0.20, delay: 0,
                               usingSpringWithDamping: 0.82, initialSpringVelocity: 0.2,
                               options: [.allowUserInteraction]) {
                    snap?.transform = .identity
                    snap?.frame = destFrame
                } completion: { _ in
                    snap?.removeFromSuperview()
                    origTile?.alpha = 1
                    self.reloadAll(resetToRecent: false)
                }
            }

        default:
            break
        }
    }

    private func cancelActiveDrag() {
        dragSnapshot?.removeFromSuperview()
        dragSnapshot = nil
        dragOriginalAlphaTile?.alpha = 1
        dragOriginalAlphaTile = nil
        dragSourceIndex = nil
        dragCurrentIndex = nil
        dragCategoryID = nil
        isDragDeleteHighlighted = false
        dragDeleteZone.isHidden = true
        dragDeleteZone.alpha = 0
    }

    // MARK: - Layout

    public override func layoutSubviews() {
        super.layoutSubviews()
        let sepH = 1 / max(1, window?.screen.scale ?? 2)
        // V99 (#8): Inset divider under "Objekte" title so it doesn't touch outer edges.
        headerDivider.frame = CGRect(x: 16, y: 0, width: max(0, bounds.width - 32), height: sepH)

        let barH: CGFloat = 64
        bottomBar.frame = CGRect(x: 0, y: max(0, bounds.height - barH), width: bounds.width, height: barH)
        bottomBarDivider.frame = CGRect(x: 0, y: 0, width: bottomBar.bounds.width, height: sepH)
        categoryScroll.frame = CGRect(x: 0, y: 1, width: bottomBar.bounds.width, height: barH - 1)
        layoutCategoryStrip()

        pageClipView.frame = CGRect(x: 0, y: sepH, width: bounds.width,
                                    height: max(1, bounds.height - barH - sepH))
        if currentPageView.transform.isIdentity {
            currentPageView.frame = pageClipView.bounds
        }

        // V100 (#7): Tightly size the red drop zone around its actual icon + label width
        // with balanced horizontal padding so no empty red tail sticks out on the right.
        let delH: CGFloat = 36
        let iconSide: CGFloat = 15
        let iconGap: CGFloat = 6
        let sidePad: CGFloat = 16
        let maxTextW = max(60, bounds.width - 36 - sidePad * 2 - iconSide - iconGap)
        let textW = ceil(dragDeleteLabel.sizeThatFits(CGSize(width: maxTextW, height: delH)).width)
        let delW = min(bounds.width - 32, sidePad + iconSide + iconGap + textW + sidePad)
        dragDeleteZone.frame = CGRect(x: (bounds.width - delW) * 0.5,
                                      y: bottomBar.frame.minY - delH - 10,
                                      width: delW, height: delH)
        dragDeleteIcon.frame = CGRect(x: sidePad, y: (delH - iconSide) * 0.5,
                                      width: iconSide, height: iconSide)
        dragDeleteLabel.frame = CGRect(x: sidePad + iconSide + iconGap, y: 0,
                                       width: max(40, delW - sidePad * 2 - iconSide - iconGap),
                                       height: delH)
    }

    private func layoutCategoryStrip() {
        let side: CGFloat = 46
        let gap: CGFloat = 10
        let y = (categoryScroll.bounds.height - side) * 0.5
        for (idx, btn) in categoryButtons.enumerated() {
            btn.frame = CGRect(x: CGFloat(idx) * (side + gap), y: y, width: side, height: side)
        }
        let totalW = categoryButtons.isEmpty
            ? 0
            : CGFloat(categoryButtons.count) * side + CGFloat(categoryButtons.count - 1) * gap
        categoryScroll.contentSize = CGSize(width: totalW, height: categoryScroll.bounds.height)
    }
}

// MARK: - Single Category Page (Category Name + 3-Column Checkerboard Grid)

private final class ObjectsCategoryPageView: UIView {
    var onTapObject: ((SavedObject, UIView, Bool) -> Void)?
    var onLongPressDrag: ((UILongPressGestureRecognizer, Int, UIView) -> Void)?

    private let categoryNameLabel = UILabel()
    let gridScroll = UIScrollView()
    private let emptyLabel = UILabel()
    private var tileViews: [ObjectGridTileView] = []
    private var objects: [SavedObject] = []
    private var allowsReorder = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        categoryNameLabel.font = AppTheme.futuraDemi(13.5)
        categoryNameLabel.textColor = AppTheme.muted
        categoryNameLabel.textAlignment = .left
        categoryNameLabel.lineBreakMode = .byTruncatingTail
        addSubview(categoryNameLabel)

        gridScroll.backgroundColor = .clear
        gridScroll.showsVerticalScrollIndicator = true
        gridScroll.alwaysBounceVertical = true
        addSubview(gridScroll)

        emptyLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        emptyLabel.textColor = AppTheme.muted
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        addSubview(emptyLabel)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(categoryTitle: String,
                   objects: [SavedObject],
                   allowsReorder: Bool,
                   emptyText: String) {
        self.objects = objects
        self.allowsReorder = allowsReorder
        categoryNameLabel.text = categoryTitle
        emptyLabel.text = emptyText
        emptyLabel.isHidden = !objects.isEmpty

        tileViews.forEach { $0.removeFromSuperview() }
        tileViews.removeAll()

        let store = ObjectsLibraryStore.shared
        for (idx, obj) in objects.enumerated() {
            let tile = ObjectGridTileView(frame: .zero)
            tile.objectID = obj.id
            tile.tag = idx
            tile.setImage(store.thumbnailImage(for: obj))
            tile.onTap = { [weak self, weak tile] wasPencil in
                guard let self, let tile, self.objects.indices.contains(tile.tag) else { return }
                self.onTapObject?(self.objects[tile.tag], tile, wasPencil)
            }
            if allowsReorder {
                let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
                lp.minimumPressDuration = 0.28
                tile.addGestureRecognizer(lp)
            }
            gridScroll.addSubview(tile)
            tileViews.append(tile)
        }
        setNeedsLayout()
    }

    func updateOrderAnimated(objects newObjects: [SavedObject], draggingIndex: Int) {
        self.objects = newObjects
        var map: [UUID: ObjectGridTileView] = [:]
        for tv in tileViews { map[tv.objectID] = tv }
        var reordered: [ObjectGridTileView] = []
        reordered.reserveCapacity(newObjects.count)
        for (idx, obj) in newObjects.enumerated() {
            if let existing = map[obj.id] {
                existing.tag = idx
                existing.alpha = (idx == draggingIndex) ? 0.18 : 1.0
                reordered.append(existing)
            }
        }
        if reordered.count == newObjects.count {
            tileViews = reordered
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.84, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutGridTiles()
            }
        }
    }

    func tileView(at index: Int) -> UIView? {
        tileViews.indices.contains(index) ? tileViews[index] : nil
    }

    func tileIndex(atGridPoint pt: CGPoint) -> Int? {
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        let cols = 3
        let side = floor((gridScroll.bounds.width - pad * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        guard side > 10 else { return nil }
        let col = max(0, min(cols - 1, Int(floor((pt.x - pad + gap * 0.5) / (side + gap)))))
        let row = max(0, Int(floor((pt.y - 4 + gap * 0.5) / (side + gap))))
        let idx = row * cols + col
        guard !objects.isEmpty else { return nil }
        return max(0, min(objects.count - 1, idx))
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard let tile = gesture.view as? ObjectGridTileView else { return }
        onLongPressDrag?(gesture, tile.tag, tile)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let padX: CGFloat = 16
        categoryNameLabel.frame = CGRect(x: padX, y: 10, width: max(40, bounds.width - padX * 2), height: 22)
        let gridTop: CGFloat = 38
        gridScroll.frame = CGRect(x: 0, y: gridTop, width: bounds.width,
                                  height: max(1, bounds.height - gridTop))
        emptyLabel.frame = CGRect(x: 24, y: gridTop + 36, width: max(80, bounds.width - 48), height: 90)
        layoutGridTiles()
    }

    private func layoutGridTiles() {
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        let cols = 3
        let side = max(24, floor((gridScroll.bounds.width - pad * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols)))
        for (idx, tile) in tileViews.enumerated() {
            let row = idx / cols
            let col = idx % cols
            tile.frame = CGRect(
                x: pad + CGFloat(col) * (side + gap),
                y: 4 + CGFloat(row) * (side + gap),
                width: side,
                height: side)
        }
        let rows = Int(ceil(Double(tileViews.count) / Double(cols)))
        let contentH = rows > 0 ? (4 + CGFloat(rows) * side + CGFloat(max(0, rows - 1)) * gap + 18) : 0
        gridScroll.contentSize = CGSize(width: gridScroll.bounds.width, height: contentH)
    }
}

// MARK: - Square Checkerboard Object Tile with Smooth Hover & Press Animation

private final class ObjectGridTileView: UIControl {
    var objectID = UUID()
    var onTap: ((Bool) -> Void)?

    private let checker = TransparencyCheckerboardView(frame: .zero)
    private let imageView = UIImageView()
    private let borderOverlay = UIView()
    private var isHovered = false
    private var wasPressedByPencil = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        clipsToBounds = true

        checker.tileSize = 9
        checker.isUserInteractionEnabled = false
        addSubview(checker)

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        borderOverlay.backgroundColor = .clear
        borderOverlay.layer.cornerRadius = 12
        borderOverlay.layer.cornerCurve = .continuous
        borderOverlay.layer.borderWidth = 0.75
        borderOverlay.layer.borderColor = AppTheme.border.cgColor
        borderOverlay.isUserInteractionEnabled = false
        addSubview(borderOverlay)

        addTarget(self, action: #selector(didTap), for: .touchUpInside)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorder()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func setImage(_ image: UIImage?) {
        imageView.image = image
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        checker.frame = bounds
        borderOverlay.frame = bounds
        imageView.frame = bounds.insetBy(dx: 7, dy: 7)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool {
        didSet { updateMotion() }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let active = (gesture.state == .began || gesture.state == .changed)
        guard active != isHovered else { return }
        isHovered = active
        updateMotion()
        updateBorder()
    }

    private func updateBorder() {
        borderOverlay.layer.borderWidth = isHovered ? 1.5 : 0.75
        borderOverlay.layer.borderColor = isHovered
            ? AppTheme.penSelection.withAlphaComponent(0.75).cgColor
            : AppTheme.border.cgColor
    }

    private func updateMotion() {
        let scale: CGFloat = isHighlighted ? 0.93 : (isHovered ? 1.045 : 1.0)
        UIView.animate(withDuration: 0.16, delay: 0,
                       usingSpringWithDamping: 0.78, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    @objc private func didTap() {
        onTap?(wasPressedByPencil)
    }
}

// MARK: - Bottom Bar White Rounded-Square Category Tile

private final class CategoryTileButton: UIControl {
    private let card = UIView()
    private let imageView = UIImageView()
    private var isSelectedTile = false
    private var isHovered = false
    private(set) var wasPressedByPencil = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        card.backgroundColor = .white
        card.layer.cornerRadius = 11
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.08
        card.layer.shadowRadius = 4
        card.layer.shadowOffset = CGSize(width: 0, height: 1)
        card.isUserInteractionEnabled = false
        addSubview(card)

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        card.addSubview(imageView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configureRecent(selected: Bool) {
        // V99 (#8): Use the Stopwatch/Timer icon from Bar 2 (`G12TimerBlack`) for "Zuletzt".
        let timerIcon = UIImage(named: "G12TimerBlack", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysTemplate)
        imageView.image = timerIcon
        imageView.tintColor = selected ? AppTheme.penSelection : UIColor(white: 0.25, alpha: 1)
        setSelected(selected)
    }

    func configureCategory(thumbnail: UIImage?, selected: Bool) {
        if let thumb = thumbnail {
            imageView.image = thumb.withRenderingMode(.alwaysOriginal)
        } else {
            let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            imageView.image = UIImage(systemName: "square.grid.2x2", withConfiguration: cfg)
            imageView.tintColor = UIColor(white: 0.40, alpha: 1)
        }
        setSelected(selected)
    }

    func setSelected(_ selected: Bool) {
        isSelectedTile = selected
        updateCardAppearance()
        if imageView.image?.renderingMode == .alwaysTemplate || imageView.image?.isSymbolImage == true {
            imageView.tintColor = selected ? AppTheme.penSelection : UIColor(white: 0.25, alpha: 1)
        }
    }

    private func updateCardAppearance() {
        if isSelectedTile {
            card.layer.borderWidth = 2.0
            card.layer.borderColor = AppTheme.penSelection.cgColor
        } else if isHovered {
            card.layer.borderWidth = 1.5
            card.layer.borderColor = AppTheme.penSelection.withAlphaComponent(0.65).cgColor
        } else {
            card.layer.borderWidth = 0.75
            card.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        }
        card.layer.shadowOpacity = isHovered ? 0.20 : 0.08
        card.layer.shadowRadius = isHovered ? 8.5 : 4.0
        card.layer.shadowOffset = isHovered ? CGSize(width: 0, height: 4) : CGSize(width: 0, height: 1)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let prevTransform = card.transform
        card.transform = .identity
        card.frame = bounds
        imageView.frame = card.bounds.insetBy(dx: 7, dy: 7)
        card.transform = prevTransform
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool { didSet { updateMotion() } }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let active = (gesture.state == .began || gesture.state == .changed)
        guard active != isHovered else { return }
        isHovered = active
        updateMotion()
    }

    private func updateMotion() {
        // V99 (#8): Smooth spring lift + soft glow shadow + gentle scale on bottom category tiles.
        let transform: CGAffineTransform
        if isHighlighted {
            transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
        } else if isHovered {
            transform = CGAffineTransform(translationX: 0, y: -3.0).scaledBy(x: 1.11, y: 1.11)
        } else {
            transform = .identity
        }
        UIView.animate(withDuration: 0.20, delay: 0,
                       usingSpringWithDamping: 0.72, initialSpringVelocity: 0.35,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.card.transform = transform
            self.updateCardAppearance()
        }
    }
}

// MARK: - Objects Settings Subpage (Reorder, Rename, Delete Categories + Reset Actions)

public final class ObjectsSettingsView: UIView {
    public weak var presenterViewController: UIViewController?
    public var onInteractionFeedback: ((UIView, Bool) -> Void)?

    private let headerDivider = UIView()
    private let sectionHintLabel = UILabel()
    private let listScroll = UIScrollView()
    private var rowViews: [CategorySettingsRowView] = []
    private let emptyLabel = UILabel()

    private let footerDivider = UIView()
    private let resetRecentButton = RoundedActionButton(frame: .zero)
    private let resetActionsDivider = UIView()
    private let resetAllButton = RoundedActionButton(frame: .zero)

    private var dragSnapshot: UIView?
    private var draggingIndex: Int?
    private let hapticSelection = UISelectionFeedbackGenerator()
    private let hapticImpact = UIImpactFeedbackGenerator(style: .medium)
    private var canvasFeedbackStorage: UIFeedbackGenerator?

    @available(iOS 17.5, *)
    private var canvasFeedback: UICanvasFeedbackGenerator {
        if let cached = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return cached }
        let gen = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = gen
        return gen
    }

    private func emitReorderHaptic(at point: CGPoint, impact: Bool = false) {
        if #available(iOS 17.5, *) {
            if impact {
                canvasFeedback.pathCompleted(at: point)
            } else {
                canvasFeedback.alignmentOccurred(at: point)
            }
            canvasFeedback.prepare()
        }
        if impact {
            hapticImpact.impactOccurred()
            hapticImpact.prepare()
        } else {
            hapticSelection.selectionChanged()
            hapticSelection.prepare()
        }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        headerDivider.backgroundColor = AppTheme.border
        addSubview(headerDivider)

        // V99 (#8): Clean description without "(ziehen zum Sortieren)".
        sectionHintLabel.text = "Kategorien verwalten"
        sectionHintLabel.font = AppTheme.futuraDemi(12.5)
        sectionHintLabel.textColor = AppTheme.muted
        addSubview(sectionHintLabel)

        listScroll.backgroundColor = .clear
        listScroll.showsVerticalScrollIndicator = true
        listScroll.alwaysBounceVertical = true
        addSubview(listScroll)

        emptyLabel.text = "Keine Kategorien vorhanden."
        emptyLabel.font = AppTheme.futuraDemi(13.5)
        emptyLabel.textColor = AppTheme.muted
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        footerDivider.backgroundColor = AppTheme.border
        addSubview(footerDivider)

        // V99 (#8): Standard grouped settings action rows identical to Color Palette Settings.
        resetRecentButton.setLabel("Kategorie Zuletzt zurücksetzen", destructive: false)
        resetRecentButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        resetRecentButton.addTarget(self, action: #selector(tappedResetRecent), for: .touchUpInside)
        addSubview(resetRecentButton)

        resetActionsDivider.backgroundColor = AppTheme.border
        addSubview(resetActionsDivider)

        resetAllButton.setLabel("Alle Kategorien zurücksetzen", destructive: true)
        resetAllButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetAllButton.addTarget(self, action: #selector(tappedResetAll), for: .touchUpInside)
        addSubview(resetAllButton)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreChanged),
            name: ObjectsLibraryStore.didChangeNotification,
            object: nil)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.headerDivider.backgroundColor = AppTheme.border
            self.footerDivider.backgroundColor = AppTheme.border
            self.resetActionsDivider.backgroundColor = AppTheme.border
            self.reload()
        }

        reload()
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleStoreChanged() {
        guard dragSnapshot == nil else { return }
        reload()
    }

    public func reload() {
        rowViews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()

        let store = ObjectsLibraryStore.shared
        emptyLabel.isHidden = !store.categories.isEmpty

        for (idx, cat) in store.categories.enumerated() {
            let row = CategorySettingsRowView(frame: .zero)
            row.categoryID = cat.id
            row.tag = idx
            let thumb = cat.objects.first.flatMap { store.thumbnailImage(for: $0) }
            row.configure(name: cat.name,
                          countText: "\(cat.objects.count) / \(ObjectsLibraryStore.maxObjectsPerCategory)",
                          thumbnail: thumb)
            let cid = cat.id
            let cname = cat.name
            row.onRename = { [weak self] in
                self?.promptRenameCategory(id: cid, currentName: cname)
            }
            row.onDelete = { [weak self] in
                self?.promptDeleteCategory(id: cid, name: cname)
            }
            row.onDragReorder = { [weak self, weak row] gesture in
                guard let self, let row else { return }
                self.handleRowDrag(gesture, row: row)
            }
            listScroll.addSubview(row)
            rowViews.append(row)
        }
        setNeedsLayout()
    }

    private func handleRowDrag(_ gesture: UILongPressGestureRecognizer,
                               row: CategorySettingsRowView) {
        let locInSelf = gesture.location(in: self)
        switch gesture.state {
        case .began:
            emitReorderHaptic(at: locInSelf, impact: true)
            draggingIndex = row.tag
            let snap = row.snapshotView(afterScreenUpdates: false) ?? UIView(frame: row.bounds)
            snap.frame = row.convert(row.bounds, to: self)
            snap.layer.cornerRadius = 12
            snap.layer.shadowColor = UIColor.black.cgColor
            snap.layer.shadowOpacity = 0.22
            snap.layer.shadowRadius = 8
            snap.layer.shadowOffset = CGSize(width: 0, height: 4)
            snap.isUserInteractionEnabled = false
            addSubview(snap)
            dragSnapshot = snap
            row.alpha = 0.2
            UIView.animate(withDuration: 0.16) {
                snap.transform = CGAffineTransform(scaleX: 1.03, y: 1.03)
                snap.center.y = locInSelf.y
            }

        case .changed:
            guard let snap = dragSnapshot, let currentIdx = draggingIndex else { return }
            snap.center.y = max(listScroll.frame.minY + 12, min(listScroll.frame.maxY - 12, locInSelf.y))
            let yInList = gesture.location(in: listScroll).y
            let rowStep: CGFloat = 58
            let count = ObjectsLibraryStore.shared.categories.count
            guard count > 1 else { return }
            let targetIdx = max(0, min(count - 1, Int(floor((yInList + rowStep * 0.25) / rowStep))))
            if targetIdx != currentIdx {
                ObjectsLibraryStore.shared.moveCategory(from: currentIdx, to: targetIdx)
                let moved = rowViews.remove(at: currentIdx)
                rowViews.insert(moved, at: targetIdx)
                for (i, rv) in rowViews.enumerated() { rv.tag = i }
                draggingIndex = targetIdx
                emitReorderHaptic(at: locInSelf)
                UIView.animate(withDuration: 0.20, delay: 0,
                               usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.layoutRows()
                }
            }

        case .ended, .cancelled, .failed:
            let snap = dragSnapshot
            let finalIdx = draggingIndex
            dragSnapshot = nil
            draggingIndex = nil
            let destRow = finalIdx.flatMap { rowViews.indices.contains($0) ? rowViews[$0] : nil }
            let destFrame = destRow.map { $0.convert($0.bounds, to: self) } ?? snap?.frame ?? .zero
            UIView.animate(withDuration: 0.18, animations: {
                snap?.transform = .identity
                snap?.frame = destFrame
            }, completion: { _ in
                snap?.removeFromSuperview()
                destRow?.alpha = 1
                self.reload()
            })

        default:
            break
        }
    }

    private func promptRenameCategory(id: UUID, currentName: String) {
        guard let host = presenterViewController else { return }
        let alert = UIAlertController(title: "Kategorie umbenennen",
                                      message: nil,
                                      preferredStyle: .alert)
        alert.addTextField { tf in
            tf.text = currentName
            tf.placeholder = "Kategoriename"
            tf.clearButtonMode = .whileEditing
            tf.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Sichern", style: .default) { _ in
            let text = alert.textFields?.first?.text ?? ""
            ObjectsLibraryStore.shared.renameCategory(id: id, to: text)
        })
        host.present(alert, animated: true)
    }

    private func promptDeleteCategory(id: UUID, name: String) {
        guard let host = presenterViewController else { return }
        let alert = UIAlertController(
            title: "Kategorie löschen?",
            message: "Möchtest du „\(name)“ und alle darin enthaltenen Objekte wirklich löschen?",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            ObjectsLibraryStore.shared.deleteCategory(id: id)
        })
        host.present(alert, animated: true)
    }

    @objc private func tappedResetRecent() {
        guard let host = presenterViewController else { return }
        let alert = UIAlertController(
            title: "Kategorie Zuletzt zurücksetzen?",
            message: "Alle Einträge in „Zuletzt“ werden entfernt. Deine gespeicherten Objekte bleiben in ihren Kategorien erhalten.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { _ in
            ObjectsLibraryStore.shared.resetRecentCategory()
        })
        host.present(alert, animated: true)
    }

    @objc private func tappedResetAll() {
        guard let host = presenterViewController else { return }
        let alert = UIAlertController(
            title: "Alle Kategorien zurücksetzen?",
            message: "Alle eigenen Kategorien und Objekte werden gelöscht und die Standard-Sticker-Kategorien werden wiederhergestellt.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { _ in
            ObjectsLibraryStore.shared.resetAllCategories()
        })
        host.present(alert, animated: true)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let sepH = 1 / max(1, window?.screen.scale ?? 2)
        headerDivider.frame = CGRect(x: 16, y: 0, width: max(0, bounds.width - 32), height: sepH)
        sectionHintLabel.frame = CGRect(x: 16, y: 10, width: max(40, bounds.width - 32), height: 18)

        let footerH: CGFloat = 122
        let footerTop = max(44, bounds.height - footerH)
        footerDivider.frame = CGRect(x: 16, y: footerTop, width: max(0, bounds.width - 32), height: sepH)
        let btnW = max(80, bounds.width - 28)
        let rowH: CGFloat = 48
        let recentRect = CGRect(x: 14, y: footerTop + 12, width: btnW, height: rowH)
        let allRect = CGRect(x: 14, y: recentRect.maxY + 1, width: btnW, height: rowH)
        // V100 (#5): Transform-safe bounds/center placement so whole-button press/hover
        // scaling animates the entire button smoothly like Color Palette settings.
        resetRecentButton.setRestingFrame(recentRect)
        resetActionsDivider.frame = CGRect(x: 26, y: recentRect.maxY, width: max(0, btnW - 24), height: 1)
        resetAllButton.setRestingFrame(allRect)

        listScroll.frame = CGRect(x: 0, y: 34, width: bounds.width,
                                  height: max(1, footerTop - 36))
        emptyLabel.frame = CGRect(x: 24, y: 60, width: max(80, bounds.width - 48), height: 50)
        layoutRows()
    }

    private func layoutRows() {
        let pad: CGFloat = 14
        let rowH: CGFloat = 52
        let gap: CGFloat = 6
        let w = max(80, listScroll.bounds.width - pad * 2)
        for (idx, row) in rowViews.enumerated() {
            row.frame = CGRect(x: pad, y: 4 + CGFloat(idx) * (rowH + gap), width: w, height: rowH)
        }
        let totalH = rowViews.isEmpty ? 0 : (4 + CGFloat(rowViews.count) * (rowH + gap) + 8)
        listScroll.contentSize = CGSize(width: listScroll.bounds.width, height: totalH)
    }
}

private final class CategorySettingsRowView: UIView {
    var categoryID = UUID()
    var onRename: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDragReorder: ((UILongPressGestureRecognizer) -> Void)?

    private let dragHandle = UIImageView()
    private let thumbCard = UIView()
    private let thumbImage = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let renameButton = UIButton(type: .system)
    private let renameIconView = UIImageView()
    private let deleteButton = UIButton(type: .system)
    private let deleteIconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.07)
                : UIColor.black.withAlphaComponent(0.04)
        }
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous

        dragHandle.image = UIImage(systemName: "line.3.horizontal",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        dragHandle.tintColor = AppTheme.muted
        dragHandle.contentMode = .center
        dragHandle.isUserInteractionEnabled = true
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
        lp.minimumPressDuration = 0.12
        dragHandle.addGestureRecognizer(lp)
        addSubview(dragHandle)

        thumbCard.backgroundColor = .white
        thumbCard.layer.cornerRadius = 8
        thumbCard.layer.cornerCurve = .continuous
        thumbCard.layer.borderWidth = 0.5
        thumbCard.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        addSubview(thumbCard)

        thumbImage.contentMode = .scaleAspectFit
        thumbCard.addSubview(thumbImage)

        titleLabel.font = AppTheme.futuraDemi(14)
        titleLabel.textColor = AppTheme.ink
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        countLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .regular)
        countLabel.textColor = AppTheme.muted
        addSubview(countLabel)

        // V99 (#8): Rename uses the Bar 2 Pen icon (`BWPenBlack`/`BWPenWhite`);
        // Delete uses the Lasso `…` delete icon (`B01Delete`).
        renameButton.accessibilityLabel = "Umbenennen"
        renameButton.addTarget(self, action: #selector(didTapRename), for: .touchUpInside)
        renameIconView.contentMode = .scaleAspectFit
        renameIconView.isUserInteractionEnabled = false
        renameButton.addSubview(renameIconView)
        addSubview(renameButton)

        let deleteIcon = UIImage(named: "B01Delete", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysTemplate)
        deleteButton.accessibilityLabel = "Löschen"
        deleteButton.addTarget(self, action: #selector(didTapDelete), for: .touchUpInside)
        deleteIconView.image = deleteIcon
        deleteIconView.contentMode = .scaleAspectFit
        deleteIconView.tintColor = .systemRed
        deleteIconView.isUserInteractionEnabled = false
        deleteButton.addSubview(deleteIconView)
        addSubview(deleteButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateRenameIcon()
        }
        updateRenameIcon()
    }

    private func updateRenameIcon() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let penArt = UIImage(named: dark ? "BWPenWhite" : "BWPenBlack", in: GoodNotesEngineResources.bundle, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        renameIconView.image = penArt
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(name: String, countText: String, thumbnail: UIImage?) {
        titleLabel.text = name
        countLabel.text = countText
        if let thumb = thumbnail {
            thumbImage.image = thumb.withRenderingMode(.alwaysOriginal)
        } else {
            thumbImage.image = UIImage(systemName: "square.grid.2x2")
            thumbImage.tintColor = UIColor(white: 0.45, alpha: 1)
        }
    }

    @objc private func handleDrag(_ g: UILongPressGestureRecognizer) { onDragReorder?(g) }
    @objc private func didTapRename() { onRename?() }
    @objc private func didTapDelete() { onDelete?() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        dragHandle.frame = CGRect(x: 4, y: 0, width: 32, height: h)
        let thumbSide: CGFloat = 34
        thumbCard.frame = CGRect(x: 36, y: (h - thumbSide) * 0.5, width: thumbSide, height: thumbSide)
        thumbImage.frame = thumbCard.bounds.insetBy(dx: 4, dy: 4)

        let btnSide: CGFloat = 34
        deleteButton.frame = CGRect(x: bounds.width - 8 - btnSide, y: (h - btnSide) * 0.5,
                                    width: btnSide, height: btnSide)
        deleteIconView.frame = deleteButton.bounds.insetBy(dx: 7, dy: 7)
        renameButton.frame = CGRect(x: deleteButton.frame.minX - 2 - btnSide, y: (h - btnSide) * 0.5,
                                    width: btnSide, height: btnSide)
        renameIconView.frame = renameButton.bounds.insetBy(dx: 6, dy: 6)

        let textX = thumbCard.frame.maxX + 10
        let textW = max(40, renameButton.frame.minX - textX - 6)
        titleLabel.frame = CGRect(x: textX, y: 8, width: textW, height: 19)
        countLabel.frame = CGRect(x: textX, y: 28, width: textW, height: 15)
    }
}
