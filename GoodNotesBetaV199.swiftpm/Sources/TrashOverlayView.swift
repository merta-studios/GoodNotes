import UIKit

/// V199 (#14): The Papierkorb.
///
/// Rules the user gave, and how each one is honoured here:
/// • Grid of deleted pages AND notebooks — both in one grid, newest first.
/// • Nothing opens on tap: a tap only shows the action sheet
///   „Wiederherstellen" / „Endgültig löschen".
/// • Every card shows its name plus „Heute / Gestern / Vorgestern" and the time.
/// • Folders never appear here — deleting a folder moves its CONTENTS to the trash.
/// • Favourite/bookmark state is remembered per kind and restored on restore.
/// • Finally deleting a notebook also deletes its pages that are sitting in the trash.
/// • Top-right liquid-glass „…" button with an Apple menu:
///   Alles endgültig löschen (with confirmation), Alles wiederherstellen, Auswählen.
/// • Everything is persisted (`trashed_pages_v1.json` for pages, the library index for notebooks).
final class TrashOverlayView: UIView {
    var onDismiss: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private enum Item {
        case notebook(HomeDocumentItem)
        case page(TrashedPageRecord)

        var trashedAt: Date {
            switch self {
            case .notebook(let d): return d.trashedAt ?? .distantPast
            case .page(let p): return p.trashedAt
            }
        }
        var title: String {
            switch self {
            case .notebook(let d): return d.name
            case .page(let p): return p.documentName
            }
        }
        var subtitle: String? {
            switch self {
            case .notebook: return nil
            case .page(let p): return p.templateTitle
            }
        }
    }

    private var items: [Item] = []
    private var isSelecting = false
    private var selectedIDs = Set<String>()   // "nb:<uuid>" / "pg:<uuid>"

    // Chrome
    private let backdropView = UIView()
    private let panel = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let moreButton = GlassCloseButton(frame: .zero)
    private let doneButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let headerDivider = UIView()

    private let scrollView = UIScrollView()
    private let gridContainer = UIView()
    private let emptyLabel = UILabel()
    private let selectionBar = UIView()
    private let selectionCountLabel = UILabel()
    private let restoreSelectedButton = RoundedActionButton(frame: .zero)
    private let deleteSelectedButton = RoundedActionButton(frame: .zero)

    private var cardsByID: [String: TrashCardView] = [:]

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        buildChrome()
        reload(animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func buildChrome() {
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 0.8
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.28
        panel.layer.shadowRadius = 30
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)

        headerBar.backgroundColor = AppTheme.surface
        panel.addSubview(headerBar)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        // Liquid-glass „…" (top right) → Apple menu.
        moreButton.setSymbol(name: "ellipsis", pointSize: 14, weight: .semibold)
        moreButton.accessibilityLabel = "Weitere Optionen"
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = makeMoreMenu()
        headerBar.addSubview(moreButton)

        doneButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        doneButton.accessibilityLabel = "Auswahl beenden"
        doneButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        doneButton.isHidden = true
        doneButton.addTarget(self, action: #selector(doneSelectingTapped), for: .touchUpInside)
        headerBar.addSubview(doneButton)

        titleLabel.text = "Papierkorb"
        titleLabel.font = AppTheme.futuraDemi(17)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        subtitleLabel.font = AppTheme.futuraMedium(11.5)
        subtitleLabel.textColor = AppTheme.muted
        subtitleLabel.textAlignment = .center
        headerBar.addSubview(subtitleLabel)

        headerDivider.backgroundColor = AppTheme.border
        panel.addSubview(headerDivider)

        scrollView.backgroundColor = .clear
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = true
        panel.addSubview(scrollView)
        scrollView.addSubview(gridContainer)

        emptyLabel.text = "Keine Inhalte."
        emptyLabel.font = AppTheme.futuraMedium(14.5)
        emptyLabel.textColor = AppTheme.muted
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        gridContainer.addSubview(emptyLabel)

        selectionBar.backgroundColor = AppTheme.surface
        panel.addSubview(selectionBar)

        selectionCountLabel.font = AppTheme.futuraDemi(13)
        selectionCountLabel.textColor = AppTheme.ink
        selectionBar.addSubview(selectionCountLabel)

        restoreSelectedButton.setLabel("Wiederherstellen")
        restoreSelectedButton.setLeadingIcon(
            UIImage(named: "G13RotatePageGreen", in: .module, compatibleWith: nil)
                .map { Self.scaled($0, 18) }
                ?? UIImage(systemName: "arrow.uturn.backward"))
        restoreSelectedButton.addTarget(self, action: #selector(restoreSelectedTapped(_:)), for: .touchUpInside)
        selectionBar.addSubview(restoreSelectedButton)

        deleteSelectedButton.setLabel("Endgültig löschen", destructive: true)
        deleteSelectedButton.setLeadingIcon(
            UIImage(named: "G08DeleteRed", in: .module, compatibleWith: nil)
                .map { Self.scaled($0, 18) }
                ?? UIImage(systemName: "trash"))
        deleteSelectedButton.addTarget(self, action: #selector(deleteSelectedTapped(_:)), for: .touchUpInside)
        selectionBar.addSubview(deleteSelectedButton)
    }

    private static func scaled(_ image: UIImage, _ side: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }.withRenderingMode(.alwaysOriginal)
    }

    private func makeMoreMenu() -> UIMenu {
        let select = UIAction(title: "Auswählen",
                              image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
            self?.enterSelecting()
        }
        let restoreAll = UIAction(title: "Alles wiederherstellen",
                                  image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in
            self?.restoreAll()
        }
        let deleteAll = UIAction(title: "Alles endgültig löschen",
                                 image: UIImage(systemName: "trash"),
                                 attributes: .destructive) { [weak self] _ in
            self?.confirmDeleteAll()
        }
        return UIMenu(children: [select, restoreAll, deleteAll])
    }

    private func refreshTheme() {
        panel.backgroundColor = AppTheme.surface
        headerBar.backgroundColor = AppTheme.surface
        selectionBar.backgroundColor = AppTheme.surface
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        headerDivider.backgroundColor = AppTheme.border
        titleLabel.textColor = AppTheme.ink
        selectionCountLabel.textColor = AppTheme.ink
        emptyLabel.textColor = AppTheme.muted
    }

    // MARK: - Data

    private func reload(animated: Bool) {
        let store = DocumentLibraryStore.shared
        var next: [Item] = store.trashedNotebooks().map { .notebook($0) }
        next.append(contentsOf: store.trashedPages().map { .page($0) })
        next.sort { $0.trashedAt > $1.trashedAt }
        items = next
        selectedIDs = selectedIDs.filter { id in
            items.contains { self.identifier(for: $0) == id }
        }
        rebuildCards()
        updateChrome()
        setNeedsLayout()
        if animated {
            UIView.animate(withDuration: 0.18) { self.layoutIfNeeded() }
        }
    }

    private func identifier(for item: Item) -> String {
        switch item {
        case .notebook(let d): return "nb:\(d.id.uuidString)"
        case .page(let p): return "pg:\(p.id.uuidString)"
        }
    }

    private func rebuildCards() {
        for (_, card) in cardsByID { card.removeFromSuperview() }
        cardsByID.removeAll()
        for item in items {
            let id = identifier(for: item)
            let card = TrashCardView(
                title: item.title,
                subtitle: item.subtitle,
                dateText: Self.dateString(for: item.trashedAt),
                image: thumbnail(for: item),
                isPage: { if case .page = item { return true } else { return false } }())
            card.setSelectedBadge(isSelecting && selectedIDs.contains(id))
            card.onTap = { [weak self] in self?.handleTap(item) }
            gridContainer.addSubview(card)
            cardsByID[id] = card
        }
        emptyLabel.isHidden = !items.isEmpty
    }

    private func thumbnail(for item: Item) -> UIImage? {
        switch item {
        case .notebook(let doc):
            return DocumentLibraryStore.shared.cachedThumbnail(for: doc)
        case .page:
            // Trashed pages have no thumbnail on disk anymore — show the paper glyph.
            return UIImage(named: "B01NotizbuchColor", in: .module, compatibleWith: nil)
        }
    }

    private static func dateString(for date: Date) -> String {
        let cal = Calendar.current
        let time = DateFormatter()
        time.locale = Locale(identifier: "de_DE")
        time.dateFormat = "HH:mm"
        let clock = time.string(from: date)
        if cal.isDateInToday(date) { return "Heute, \(clock)" }
        if cal.isDateInYesterday(date) { return "Gestern, \(clock)" }
        if let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: cal.startOfDay(for: Date())),
           cal.isDate(date, inSameDayAs: twoDaysAgo) {
            return "Vorgestern, \(clock)"
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.dateFormat = "dd.MM.yyyy"
        return "\(df.string(from: date)), \(clock)"
    }

    // MARK: - Selection state

    private func enterSelecting() {
        guard !isSelecting else { return }
        isSelecting = true
        updateChrome()
        for (id, card) in cardsByID {
            card.setSelectedBadge(selectedIDs.contains(id))
        }
    }

    private func exitSelecting() {
        isSelecting = false
        selectedIDs.removeAll()
        updateChrome()
        for (_, card) in cardsByID { card.setSelectedBadge(false) }
    }

    private func updateChrome() {
        doneButton.isHidden = !isSelecting
        moreButton.isHidden = isSelecting
        closeButton.isHidden = isSelecting
        subtitleLabel.isHidden = isSelecting
        let count = selectedIDs.count
        subtitleLabel.text = items.isEmpty ? nil : "\(items.count) \(items.count == 1 ? "Objekt" : "Objekte")"
        selectionCountLabel.text = count == 0 ? "Nichts ausgewählt"
            : "\(count) \(count == 1 ? "Objekt" : "Objekte") ausgewählt"
        restoreSelectedButton.isEnabled = count > 0
        deleteSelectedButton.isEnabled = count > 0
        restoreSelectedButton.alpha = count > 0 ? 1 : 0.4
        deleteSelectedButton.alpha = count > 0 ? 1 : 0.4
        selectionBar.isHidden = !isSelecting
        setNeedsLayout()
    }

    // MARK: - Tap handling

    private func handleTap(_ item: Item) {
        let id = identifier(for: item)
        if isSelecting {
            if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
            cardsByID[id]?.setSelectedBadge(selectedIDs.contains(id))
            UISelectionFeedbackGenerator().selectionChanged()
            updateChrome()
            return
        }
        guard let host = hostViewController() else { return }
        let sheet = UIAlertController(title: item.title,
                                      message: Self.dateString(for: item.trashedAt),
                                      preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Wiederherstellen", style: .default) { [weak self] _ in
            self?.restore(items: [item])
        })
        sheet.addAction(UIAlertAction(title: "Endgültig löschen", style: .destructive) { [weak self] _ in
            self?.confirmPermanentDelete(items: [item])
        })
        sheet.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        if let pop = sheet.popoverPresentationController, let card = cardsByID[id] {
            pop.sourceView = card
            pop.sourceRect = card.bounds
        }
        host.present(sheet, animated: true)
    }

    // MARK: - Actions

    private func restore(items: [Item]) {
        let store = DocumentLibraryStore.shared
        var keptName: String?
        for item in items {
            switch item {
            case .notebook(let doc):
                store.restoreNotebookFromTrash(id: doc.id)
            case .page(let rec):
                let outcome = store.restorePageFromTrash(id: rec.id)
                if case .keptUntilNotebookRestored(let name) = outcome { keptName = name }
            }
        }
        reload(animated: true)
        if let keptName {
            presentInfo(title: "Bleibt im Papierkorb",
                        message: "Das Notizbuch „\(keptName)\" ist selbst im Papierkorb. Die Seite bleibt hier, bis das Notizbuch wiederhergestellt wird.")
        }
    }

    private func confirmPermanentDelete(items: [Item]) {
        guard let host = hostViewController() else { return }
        let count = items.count
        let alert = UIAlertController(
            title: count == 1 ? "Endgültig löschen?" : "\(count) Objekte endgültig löschen?",
            message: "Das kann nicht rückgängig gemacht werden. Wird ein Notizbuch gelöscht, verschwinden auch seine Seiten.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Endgültig löschen", style: .destructive) { [weak self] _ in
            let store = DocumentLibraryStore.shared
            for item in items {
                switch item {
                case .notebook(let doc): store.permanentlyDeleteNotebook(id: doc.id)
                case .page(let rec): store.permanentlyDeletePage(id: rec.id)
                }
            }
            self?.selectedIDs.subtract(items.map { self?.identifier(for: $0) ?? "" })
            self?.reload(animated: true)
        })
        host.present(alert, animated: true)
    }

    private func restoreAll() {
        DocumentLibraryStore.shared.restoreEntireTrash()
        reload(animated: true)
    }

    private func confirmDeleteAll() {
        guard !items.isEmpty else { return }
        guard let host = hostViewController() else { return }
        let alert = UIAlertController(title: "Papierkorb leeren?",
                                      message: "Alle Notizbücher und Seiten im Papierkorb werden endgültig gelöscht. Das kann nicht rückgängig gemacht werden!",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Alles löschen", style: .destructive) { [weak self] _ in
            DocumentLibraryStore.shared.emptyTrash()
            self?.reload(animated: true)
        })
        host.present(alert, animated: true)
    }

    private func presentInfo(title: String, message: String) {
        guard let host = hostViewController() else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        host.present(alert, animated: true)
    }

    @objc private func restoreSelectedTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let chosen = items.filter { selectedIDs.contains(identifier(for: $0)) }
        guard !chosen.isEmpty else { return }
        restore(items: chosen)
        exitSelecting()
    }

    @objc private func deleteSelectedTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let chosen = items.filter { selectedIDs.contains(identifier(for: $0)) }
        guard !chosen.isEmpty else { return }
        confirmPermanentDelete(items: chosen)
    }

    @objc private func doneSelectingTapped() {
        exitSelecting()
    }

    @objc private func closeTapped() {
        onDismiss?()
    }

    private func hostViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let r = responder {
            if let vc = r as? UIViewController { return vc }
            responder = r.next
        }
        return (UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first { $0.isKeyWindow })?.rootViewController
    }

    // MARK: - Presentation

    func presentAnimated(in host: UIView) {
        setNeedsLayout()
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let side = min(min(bounds.width - 40, bounds.height - 60), 760)
        panel.frame = CGRect(x: round((bounds.width - side) * 0.5),
                             y: round((bounds.height - side) * 0.5),
                             width: side, height: side)
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 26).cgPath

        let headerH: CGFloat = 76
        let btnSide: CGFloat = 38
        headerBar.frame = CGRect(x: 0, y: 0, width: side, height: headerH)
        closeButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        moreButton.frame = CGRect(x: side - 14 - btnSide, y: (headerH - btnSide) * 0.5,
                                  width: btnSide, height: btnSide)
        doneButton.frame = moreButton.frame
        titleLabel.frame = CGRect(x: 64, y: 16, width: max(80, side - 128), height: 22)
        subtitleLabel.frame = CGRect(x: 64, y: 38, width: max(80, side - 128), height: 16)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: side, height: 0.6)

        let barH: CGFloat = isSelecting ? 104 : 0
        selectionBar.frame = CGRect(x: 0, y: side - barH, width: side, height: barH)
        let barPad: CGFloat = 18
        selectionCountLabel.frame = CGRect(x: barPad, y: 10, width: side - barPad * 2, height: 18)
        let btnW = (side - barPad * 3) * 0.5
        restoreSelectedButton.setRestingFrame(CGRect(x: barPad, y: 34, width: btnW, height: 46))
        deleteSelectedButton.setRestingFrame(CGRect(x: barPad * 2 + btnW, y: 34, width: btnW, height: 46))

        let contentY = headerH
        let contentH = side - contentY - barH
        scrollView.frame = CGRect(x: 0, y: contentY, width: side, height: max(1, contentH))

        let pad: CGFloat = 18
        let gap: CGFloat = 16
        let columns: CGFloat = side > 620 ? 4 : 3
        let cardW = floor((side - pad * 2 - gap * (columns - 1)) / columns)
        let cardH = round(cardW * 1.42)

        if items.isEmpty {
            emptyLabel.frame = CGRect(x: pad, y: 40, width: side - pad * 2, height: 44)
            gridContainer.frame = CGRect(x: 0, y: 0, width: side, height: max(1, contentH))
            scrollView.contentSize = gridContainer.frame.size
            return
        }
        emptyLabel.frame = .zero

        for (index, item) in items.enumerated() {
            guard let card = cardsByID[identifier(for: item)] else { continue }
            let col = index % Int(columns)
            let row = index / Int(columns)
            card.frame = CGRect(x: pad + CGFloat(col) * (cardW + gap),
                                y: pad + CGFloat(row) * (cardH + gap + 34),
                                width: cardW, height: cardH + 34)
        }
        let rows = Int(ceil(Double(items.count) / Double(columns)))
        let totalH = pad + CGFloat(rows) * (cardH + gap + 34) + pad
        gridContainer.frame = CGRect(x: 0, y: 0, width: side, height: max(contentH, totalH))
        scrollView.contentSize = gridContainer.frame.size
    }
}

// MARK: - Card

/// One trash card: preview, optional selection badge, title and „Heute/Gestern, HH:MM".
private final class TrashCardView: UIView {
    var onTap: (() -> Void)?

    private let previewHost = UIView()
    private let previewClip = UIView()
    private let imageView = UIImageView()
    private let badge = UIImageView()
    private let titleLabel = UILabel()
    private let dateLabel = UILabel()
    private let tapControl = UIControl()
    private var isPressed = false

    init(title: String, subtitle: String?, dateText: String, image: UIImage?, isPage: Bool) {
        super.init(frame: .zero)

        previewHost.backgroundColor = .clear
        previewHost.layer.shadowColor = UIColor.black.cgColor
        previewHost.layer.shadowOpacity = 0.18
        previewHost.layer.shadowRadius = 8
        previewHost.layer.shadowOffset = CGSize(width: 0, height: 4)
        addSubview(previewHost)

        previewClip.backgroundColor = AppTheme.surface
        previewClip.layer.cornerRadius = 10
        previewClip.layer.cornerCurve = .continuous
        previewClip.layer.borderWidth = 0.7
        previewClip.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        previewClip.clipsToBounds = true
        previewHost.addSubview(previewClip)

        imageView.contentMode = isPage ? .center : .scaleAspectFill
        imageView.image = image
        imageView.clipsToBounds = true
        previewClip.addSubview(imageView)

        badge.image = UIImage(systemName: "checkmark.circle.fill")
        badge.tintColor = AppTheme.penSelection
        badge.backgroundColor = .white
        badge.layer.cornerRadius = 11
        badge.clipsToBounds = true
        badge.isHidden = true
        addSubview(badge)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(12.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textAlignment = .center
        addSubview(titleLabel)

        let sub = subtitle.map { " · \($0)" } ?? ""
        dateLabel.text = dateText + sub
        dateLabel.font = AppTheme.futuraMedium(10.5)
        dateLabel.textColor = AppTheme.muted
        dateLabel.textAlignment = .center
        dateLabel.lineBreakMode = .byTruncatingTail
        addSubview(dateLabel)

        tapControl.backgroundColor = .clear
        tapControl.addTarget(self, action: #selector(pressed), for: [.touchDown, .touchDragEnter])
        tapControl.addTarget(self, action: #selector(released),
                             for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        addSubview(tapControl)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:subtitle:dateText:image:isPage:)") }

    func setSelectedBadge(_ visible: Bool) {
        badge.isHidden = !visible
    }

    @objc private func pressed() {
        isPressed = true
        UIView.animate(withDuration: 0.12) {
            self.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
            self.alpha = 0.86
        }
    }

    @objc private func released() {
        let wasPressed = isPressed
        isPressed = false
        UIView.animate(withDuration: 0.16) {
            self.transform = .identity
            self.alpha = 1
        }
        if wasPressed { onTap?() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let previewH = w * 1.38
        previewHost.frame = CGRect(x: 0, y: 0, width: w, height: previewH)
        previewClip.frame = previewHost.bounds
        imageView.frame = previewClip.bounds
        badge.frame = CGRect(x: w - 26, y: 6, width: 22, height: 22)
        titleLabel.frame = CGRect(x: 2, y: previewH + 5, width: w - 4, height: 15)
        dateLabel.frame = CGRect(x: 2, y: previewH + 21, width: w - 4, height: 13)
        tapControl.frame = bounds
    }
}
