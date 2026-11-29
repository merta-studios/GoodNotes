import UIKit

/// V96 (#11) / V108 (#12): Slide-in left sidebar beneath Bar 1 & Bar 2 ("Seiten")
/// displaying live true-aspect page thumbnails, active-page highlighting, tap-to-jump,
/// drag-and-drop page reordering, and per-page quick actions (add before/after, duplicate,
/// rotate 90°/180°, change template, and delete with `B01Delete`).
final class PagesSidebarView: UIView,
                              UICollectionViewDataSource,
                              UICollectionViewDelegateFlowLayout,
                              UICollectionViewDragDelegate,
                              UICollectionViewDropDelegate {
    var onClose: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectPage: ((Int) -> Void)?
    var onAddPageAtEnd: (() -> Void)?
    var onAddPageRelative: ((Int, PageInsertPosition) -> Void)?
    var onDuplicatePage: ((Int) -> Void)?
    var onRotatePage: ((Int, PageRotationDirection) -> Void)?
    var onChangeTemplate: ((Int) -> Void)?
    var onDeletePage: ((Int) -> Void)?
    var onMovePage: ((Int, Int) -> Void)?

    /// V103 (#13): True when presented inside a bottom slide-in sheet in compact widths.
    var isSheetPresentation = false {
        didSet {
            rightDivider.isHidden = isSheetPresentation
            layer.shadowOpacity = isSheetPresentation ? 0 : 0.08
            setNeedsLayout()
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
    }

    private var pageSummaries: [PageSummary] = []
    private var activePageIndex: Int = 0
    private var thumbCache: [ThumbCacheKey: UIImage] = [:]
    private var inFlightKeys: Set<ThumbCacheKey> = []
    private let renderQueue = DispatchQueue(
        label: "de.mertastudios.goodnotes.sidebarthumbs",
        qos: .userInitiated)

    private let titleLabel = UILabel()
    private let countBadgeLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()
    private let rightDivider = UIView()
    private let collectionView: UICollectionView
    private let addPageButton = RoundedActionButton(frame: .zero)

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 14
        layout.minimumInteritemSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 14, left: 14, bottom: 18, right: 14)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)

        backgroundColor = AppTheme.surface
        clipsToBounds = false

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 2, height: 0)

        titleLabel.text = "Seiten"
        titleLabel.font = AppTheme.futuraDemi(22)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .left
        addSubview(titleLabel)

        countBadgeLabel.font = AppTheme.futuraMedium(12.5)
        countBadgeLabel.textColor = AppTheme.muted
        countBadgeLabel.textAlignment = .center
        countBadgeLabel.backgroundColor = AppTheme.modeRest
        countBadgeLabel.layer.cornerRadius = 10
        countBadgeLabel.clipsToBounds = true
        addSubview(countBadgeLabel)

        closeButton.accessibilityLabel = "Seitenleiste schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        headerDivider.backgroundColor = AppTheme.border
        headerDivider.isUserInteractionEnabled = false
        addSubview(headerDivider)

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.showsVerticalScrollIndicator = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.dragInteractionEnabled = true
        collectionView.reorderingCadence = .fast
        collectionView.register(PageThumbnailCell.self, forCellWithReuseIdentifier: PageThumbnailCell.reuseID)
        addSubview(collectionView)

        addPageButton.setLabel("Seite hinzufügen")
        addPageButton.setLeadingIcon(
            UIImage(systemName: "plus.circle.fill",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)),
            tintColor: AppTheme.penSelection)
        addPageButton.restingColor = AppTheme.modeRest
        addPageButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        addPageButton.pressedSurfaceColor = AppTheme.pressed
        addPageButton.addTarget(self, action: #selector(addPageTapped), for: .touchUpInside)
        addSubview(addPageButton)

        rightDivider.backgroundColor = AppTheme.border
        rightDivider.isUserInteractionEnabled = false
        addSubview(rightDivider)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func refreshAppearance() {
        backgroundColor = AppTheme.surface
        titleLabel.textColor = AppTheme.ink
        countBadgeLabel.textColor = AppTheme.muted
        countBadgeLabel.backgroundColor = AppTheme.modeRest
        headerDivider.backgroundColor = AppTheme.border
        rightDivider.backgroundColor = AppTheme.border
        layer.shadowColor = UIColor.black.cgColor
        addPageButton.restingColor = AppTheme.modeRest
        collectionView.reloadData()
    }

    func update(pages: [NotebookPage], revisions: [UInt64], activeIndex: Int, scrollToActive: Bool = false) {
        let clampedActive = pages.isEmpty ? 0 : max(0, min(pages.count - 1, activeIndex))
        let countChanged = pageSummaries.count != pages.count
        var summaries: [PageSummary] = []
        summaries.reserveCapacity(pages.count)
        for i in pages.indices {
            let rev = revisions.indices.contains(i) ? revisions[i] : 0
            summaries.append(PageSummary(
                index: i,
                revision: rev,
                template: pages[i].template,
                strokes: pages[i].strokes))
        }
        pageSummaries = summaries
        activePageIndex = clampedActive
        countBadgeLabel.text = "\(pages.count)"

        // Evict stale revisions so cache stays lean.
        let validKeys = Set(summaries.map { cacheKey(for: $0) })
        if thumbCache.count > validKeys.count + 16 {
            thumbCache = thumbCache.filter { validKeys.contains($0.key) }
        }

        collectionView.reloadData()
        if (scrollToActive || countChanged),
           pages.indices.contains(clampedActive),
           collectionView.bounds.height > 20 {
            let ip = IndexPath(item: clampedActive, section: 0)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pageSummaries.indices.contains(clampedActive) else { return }
                self.collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: true)
            }
        }
        setNeedsLayout()
    }

    func invalidateThumbnail(forPage index: Int) {
        thumbCache = thumbCache.filter { $0.key.index != index }
        inFlightKeys = inFlightKeys.filter { $0.index != index }
    }

    func invalidateAllThumbnails() {
        thumbCache.removeAll()
        inFlightKeys.removeAll()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }

        closeButton.frame = CGRect(x: max(12, w - 62), y: 8, width: 52, height: 52)
        let titleW = ceil(titleLabel.sizeThatFits(CGSize(width: w - 120, height: 32)).width)
        titleLabel.frame = CGRect(x: 20, y: 18, width: min(max(40, closeButton.frame.minX - 66), titleW + 4), height: 32)
        let badgeW = max(26, ceil(countBadgeLabel.sizeThatFits(CGSize(width: 60, height: 22)).width) + 14)
        countBadgeLabel.frame = CGRect(
            x: min(closeButton.frame.minX - badgeW - 8, titleLabel.frame.maxX + 8),
            y: 23,
            width: badgeW,
            height: 22)
        countBadgeLabel.layer.cornerRadius = 11

        let headerH: CGFloat = 64
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.5, width: w, height: 0.5)

        let footerSafe = max(12, safeAreaInsets.bottom)
        let footerH: CGFloat = 46 + footerSafe + 10
        let btnW = max(120, w - 28)
        addPageButton.setRestingFrame(CGRect(x: 14, y: h - footerSafe - 46, width: btnW, height: 46))

        collectionView.frame = CGRect(
            x: 0,
            y: headerH,
            width: w,
            height: max(40, h - headerH - footerH))
        rightDivider.frame = CGRect(x: w - 0.5, y: 0, width: 0.5, height: h)
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onClose?()
    }

    @objc private func addPageTapped() {
        onInteraction?(addPageButton, addPageButton.wasPressedByPencil)
        onAddPageAtEnd?()
    }

    // MARK: - Thumbnail Rendering

    private func cacheKey(for summary: PageSummary) -> ThumbCacheKey {
        ThumbCacheKey(
            index: summary.index,
            revision: summary.revision,
            aspectKey: Int((summary.template.aspectRatio * 1000).rounded()))
    }

    private func requestThumbnailIfNeeded(for summary: PageSummary) {
        let key = cacheKey(for: summary)
        guard thumbCache[key] == nil, !inFlightKeys.contains(key) else { return }
        inFlightKeys.insert(key)
        let strokes = summary.strokes
        let template = summary.template
        let aspect = max(0.25, min(3.5, template.aspectRatio))
        let maxSide: CGFloat = 340
        let pixelSize: CGSize = aspect >= 1
            ? CGSize(width: round(maxSide / aspect), height: maxSide)
            : CGSize(width: maxSide, height: round(maxSide * aspect))
        renderQueue.async { [weak self] in
            let image = PassivePageRenderer.render(
                strokes: strokes,
                template: template,
                pixelSize: pixelSize)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlightKeys.remove(key)
                guard let image else { return }
                self.thumbCache[key] = image
                if self.pageSummaries.indices.contains(summary.index),
                   self.cacheKey(for: self.pageSummaries[summary.index]) == key {
                    let ip = IndexPath(item: summary.index, section: 0)
                    if let cell = self.collectionView.cellForItem(at: ip) as? PageThumbnailCell {
                        cell.setThumbnail(image, aspect: template.aspectRatio)
                    }
                }
            }
        }
    }

    private static func menuIcon(assetName: String, fallbackSymbol: String, tint: UIColor? = nil) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            let rendered = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
            }
            if let tint {
                return rendered.withTintColor(tint, renderingMode: .alwaysOriginal)
            }
            return rendered.withRenderingMode(.alwaysOriginal)
        }
        let img = UIImage(systemName: fallbackSymbol,
                          withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        if let tint { return img?.withTintColor(tint, renderingMode: .alwaysOriginal) }
        return img
    }

    private func buildPageActionsMenu(for index: Int) -> UIMenu {
        let canDelete = pageSummaries.count > 1

        let addBefore = UIAction(
            title: "Seite davor hinzufügen",
            image: UIImage(systemName: "doc.badge.plus")
        ) { [weak self] _ in
            self?.onAddPageRelative?(index, .beforeCurrent)
        }
        let addAfter = UIAction(
            title: "Seite danach hinzufügen",
            image: UIImage(systemName: "doc.badge.plus")
        ) { [weak self] _ in
            self?.onAddPageRelative?(index, .afterCurrent)
        }
        let duplicate = UIAction(
            title: "Seite duplizieren",
            image: UIImage(systemName: "plus.square.on.square")
        ) { [weak self] _ in
            self?.onDuplicatePage?(index)
        }

        let rotateMenu = UIMenu(
            title: "Seite drehen",
            image: Self.menuIcon(assetName: "G13RotatePageGreen", fallbackSymbol: "rotate.right"),
            children: [
                UIAction(
                    title: "90° nach rechts",
                    image: Self.menuIcon(assetName: "G13RotateRightGreen", fallbackSymbol: "rotate.right")
                ) { [weak self] _ in
                    self?.onRotatePage?(index, .clockwise90)
                },
                UIAction(
                    title: "90° nach links",
                    image: Self.menuIcon(assetName: "G13RotateLeftGreen", fallbackSymbol: "rotate.left")
                ) { [weak self] _ in
                    self?.onRotatePage?(index, .counterClockwise90)
                },
                UIAction(
                    title: "Um 180° drehen",
                    image: Self.menuIcon(assetName: "G13Rotate180Green", fallbackSymbol: "arrow.triangle.2.circlepath")
                ) { [weak self] _ in
                    self?.onRotatePage?(index, .rotate180)
                }
            ])

        let changeTpl = UIAction(
            title: "Vorlage ändern",
            image: Self.menuIcon(assetName: "G14ChangeTemplateGreen", fallbackSymbol: "doc.plaintext")
        ) { [weak self] _ in
            self?.onChangeTemplate?(index)
        }

        let deleteAction = UIAction(
            title: "Seite löschen",
            image: Self.menuIcon(assetName: "B01Delete", fallbackSymbol: "trash", tint: .systemRed),
            attributes: canDelete ? [.destructive] : [.destructive, .disabled]
        ) { [weak self] _ in
            self?.onDeletePage?(index)
        }

        return UIMenu(title: "Seite \(index + 1)", children: [
            UIMenu(options: .displayInline, children: [addBefore, addAfter, duplicate]),
            UIMenu(options: .displayInline, children: [rotateMenu, changeTpl]),
            UIMenu(options: .displayInline, children: [deleteAction])
        ])
    }

    // MARK: - UICollectionViewDataSource & DelegateFlowLayout

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        pageSummaries.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PageThumbnailCell.reuseID,
            for: indexPath) as? PageThumbnailCell else {
            return UICollectionViewCell()
        }
        let summary = pageSummaries[indexPath.item]
        let key = cacheKey(for: summary)
        let cached = thumbCache[key]
        if cached == nil {
            requestThumbnailIfNeeded(for: summary)
        }
        cell.configure(
            pageNumber: indexPath.item + 1,
            isActive: indexPath.item == activePageIndex,
            aspect: summary.template.aspectRatio,
            paperColor: summary.template.resolvedPaperUIColor,
            thumbnail: cached,
            menu: buildPageActionsMenu(for: indexPath.item))
        return cell
    }

    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let usableW = max(120, collectionView.bounds.width - 28)
        if isSheetPresentation && usableW >= 320 {
            let colW = floor((usableW - 10) * 0.5)
            return CGSize(width: colW, height: 196)
        }
        return CGSize(width: usableW, height: 214)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard pageSummaries.indices.contains(indexPath.item) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        onSelectPage?(indexPath.item)
    }

    // MARK: - Drag & Drop Page Reordering

    func collectionView(_ collectionView: UICollectionView,
                        itemsForBeginning session: UIDragSession,
                        at indexPath: IndexPath) -> [UIDragItem] {
        guard pageSummaries.count > 1, pageSummaries.indices.contains(indexPath.item) else { return [] }
        let itemProvider = NSItemProvider(object: "\(indexPath.item)" as NSString)
        let dragItem = UIDragItem(itemProvider: itemProvider)
        dragItem.localObject = indexPath.item
        return [dragItem]
    }

    func collectionView(_ collectionView: UICollectionView,
                        dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        guard session.localDragSession != nil else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView,
                        performDropWith coordinator: UICollectionViewDropCoordinator) {
        guard let item = coordinator.items.first,
              let sourceIP = item.sourceIndexPath else { return }
        let destIP = coordinator.destinationIndexPath ??
            IndexPath(item: max(0, pageSummaries.count - 1), section: 0)
        guard sourceIP.item != destIP.item,
              pageSummaries.indices.contains(sourceIP.item),
              pageSummaries.indices.contains(destIP.item) else { return }

        let moved = pageSummaries.remove(at: sourceIP.item)
        pageSummaries.insert(moved, at: destIP.item)
        collectionView.moveItem(at: sourceIP, to: destIP)
        coordinator.drop(item.dragItem, toItemAt: destIP)
        UISelectionFeedbackGenerator().selectionChanged()
        let src = sourceIP.item
        let dst = destIP.item
        DispatchQueue.main.async { [weak self] in
            self?.onMovePage?(src, dst)
        }
    }

    // Absorb stray touches inside the sidebar so canvas gestures beneath never fire.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

// MARK: - Page Thumbnail Cell

private final class PageThumbnailCell: UICollectionViewCell {
    static let reuseID = "PageThumbnailCell"

    private let previewShadowWrap = UIView()
    private let previewImageView = UIImageView()
    private let activeBorderView = UIView()
    private let pageNumberLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    private var pageAspect: CGFloat = InkGeometry.pageAspect
    private var isActivePage = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        previewShadowWrap.backgroundColor = .clear
        previewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        previewShadowWrap.layer.shadowOpacity = 0.14
        previewShadowWrap.layer.shadowRadius = 7
        previewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 3)
        previewShadowWrap.isUserInteractionEnabled = false
        contentView.addSubview(previewShadowWrap)

        previewImageView.contentMode = .scaleToFill
        previewImageView.layer.cornerRadius = 8
        previewImageView.clipsToBounds = true
        previewImageView.layer.borderWidth = 0.5
        previewImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        previewShadowWrap.addSubview(previewImageView)

        activeBorderView.backgroundColor = .clear
        activeBorderView.layer.cornerRadius = 11
        activeBorderView.layer.borderWidth = 2.6
        activeBorderView.layer.borderColor = AppTheme.penSelection.cgColor
        activeBorderView.isUserInteractionEnabled = false
        activeBorderView.isHidden = true
        contentView.addSubview(activeBorderView)

        pageNumberLabel.font = AppTheme.futuraMedium(13)
        pageNumberLabel.textAlignment = .center
        contentView.addSubview(pageNumberLabel)

        let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        moreButton.setImage(UIImage(systemName: "ellipsis.circle.fill", withConfiguration: cfg), for: .normal)
        moreButton.tintColor = AppTheme.muted
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.accessibilityLabel = "Seitenoptionen"
        moreButton.isPointerInteractionEnabled = true
        contentView.addSubview(moreButton)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(pageNumber: Int,
                   isActive: Bool,
                   aspect: CGFloat,
                   paperColor: UIColor,
                   thumbnail: UIImage?,
                   menu: UIMenu) {
        pageAspect = max(0.25, min(3.5, aspect))
        isActivePage = isActive
        previewImageView.backgroundColor = paperColor
        previewImageView.image = thumbnail
        activeBorderView.isHidden = !isActive
        activeBorderView.layer.borderColor = AppTheme.penSelection.cgColor
        pageNumberLabel.text = "\(pageNumber)"
        pageNumberLabel.font = isActive ? AppTheme.futuraDemi(13.5) : AppTheme.futuraMedium(13)
        pageNumberLabel.textColor = isActive ? AppTheme.penSelection : AppTheme.muted
        moreButton.menu = menu
        moreButton.tintColor = isActive ? AppTheme.penSelection : AppTheme.muted
        setNeedsLayout()
    }

    func setThumbnail(_ image: UIImage, aspect: CGFloat) {
        pageAspect = max(0.25, min(3.5, aspect))
        previewImageView.image = image
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let h = contentView.bounds.height
        let footerH: CGFloat = 28
        let maxW = max(40, w - 20)
        let maxH = max(40, h - footerH - 12)

        let fitW: CGFloat
        let fitH: CGFloat
        if maxW * pageAspect <= maxH {
            fitW = maxW
            fitH = maxW * pageAspect
        } else {
            fitH = maxH
            fitW = maxH / pageAspect
        }
        let thumbFrame = CGRect(
            x: round((w - fitW) * 0.5),
            y: round(6 + (maxH - fitH) * 0.5),
            width: round(fitW),
            height: round(fitH))
        previewShadowWrap.frame = thumbFrame
        previewImageView.frame = previewShadowWrap.bounds
        previewShadowWrap.layer.shadowPath = UIBezierPath(
            roundedRect: previewShadowWrap.bounds,
            cornerRadius: 8).cgPath
        activeBorderView.frame = thumbFrame.insetBy(dx: -3.5, dy: -3.5)

        let footerY = max(thumbFrame.maxY + 4, h - footerH)
        let moreSize: CGFloat = 28
        moreButton.frame = CGRect(
            x: min(w - moreSize - 4, thumbFrame.maxX - moreSize + 6),
            y: footerY,
            width: moreSize,
            height: moreSize)
        pageNumberLabel.frame = CGRect(
            x: 34,
            y: footerY + 2,
            width: max(30, w - 68),
            height: 24)
    }
}
