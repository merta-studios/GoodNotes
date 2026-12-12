import UIKit

// V210 (#6): Papierkorb-Fenster (Einstellungen → „Papierkorb", unter „Anderes",
// über „Hilfe"). Raster aller gelöschten Seiten (Vorschau + Name), NICHT öffnbar.
// Klick auf eine Karte → „Wiederherstellen" / „Bewegen" / „Endgültig löschen" MIT
// BLATTWERK-ICONS. Endgültig löschen MIT Bestätigung. Bewegen öffnet das
// Bewegen-Fenster mit „1 gelöschte Seite". Oben rechts Auswahl-Button (im Auswahl-
// Modus: Alle auswählen/abwählen) + dieselben 3 Aktionen für die Auswahl.
// Sortierung nach Löschzeit (neueste zuerst).

final class TrashWindowView: UIView {

    var onClose: (() -> Void)?

    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let selectButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let headerDivider = UIView()
    private let gridScroll = TrashGridScrollView()
    private let emptyLabel = UILabel()
    /// Aktions-Leiste UNTEN (nur im Auswahlmodus) — 3 Aktionen MIT BLATTWERK-ICONS.
    private let selectionBar = UIView()
    private let restoreButton = UIButton(type: .system)
    private let moveButton = UIButton(type: .system)
    private let purgeButton = UIButton(type: .system)

    private var itemCards: [UUID: TrashItemCard] = [:]
    private var selectionMode = false
    private var selectedIDs: Set<UUID> = []

    private static let cardW: CGFloat = 150
    private static let cardPreviewH: CGFloat = 112

    // MARK: - Present

    // V211 (#6): „Papierkorb INS Einstellungen-Fenster integriert, KEIN eigenes Fenster" —
    // der Inhalt wird als SEITE im Einstellungen-Overlay gerendert (Rechts-nach-links-
    // Slide + GlassBackButton + GlassCloseButton liefert der Settings-Header selbst).

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        panel.backgroundColor = .clear
        addSubview(panel)
        panel.addSubview(panelClip)
        panelClip.clipsToBounds = true

        // Titel/Kreuz liegen beim Settings-Header („wie der Kreuz-Button" = GlassCloseButton).
        titleLabel.isHidden = true
        closeButton.isHidden = true

        // Oben rechts: Auswahl (im Auswahlmodus: Alle auswählen/abwählen).
        selectButton.setTitle("Auswahl", for: .normal)
        selectButton.titleLabel?.font = AppTheme.futuraDemi(13.5)
        selectButton.setTitleColor(AppTheme.penSelection, for: .normal)
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)
        panelClip.addSubview(selectButton)

        doneButton.setTitle("Fertig", for: .normal)
        doneButton.titleLabel?.font = AppTheme.futuraDemi(13.5)
        doneButton.setTitleColor(AppTheme.penSelection, for: .normal)
        doneButton.isHidden = true
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        panelClip.addSubview(doneButton)

        headerDivider.backgroundColor = AppTheme.border
        panelClip.addSubview(headerDivider)

        // V211 (#6): „die Sachen im Papierkorb kann man nicht anklicken" — UIControl-
        // Touches brechen das Scrollen (touchesShouldCancel default = false bei UIControl)
        // UND das Check-Badge schluckte Klicks. Eigener Scroll + alles nicht-interaktiv
        // außer der Karte selbst.
        gridScroll.alwaysBounceVertical = true
        gridScroll.backgroundColor = .clear
        gridScroll.delaysContentTouches = false
        panelClip.addSubview(gridScroll)

        emptyLabel.text = "Der Papierkorb ist leer."
        emptyLabel.font = AppTheme.futuraMedium(13)
        emptyLabel.textColor = AppTheme.muted
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        panelClip.addSubview(emptyLabel)

        selectionBar.backgroundColor = AppTheme.surface
        selectionBar.layer.borderWidth = 1
        selectionBar.layer.borderColor = AppTheme.border.cgColor
        selectionBar.isHidden = true
        panelClip.addSubview(selectionBar)
        for (btn, title, icon) in [
            (restoreButton, "Wiederherstellen", "B03ArrowLeftBlack"),
            (moveButton, "Bewegen", "B04MoveBookGreen"),
            (purgeButton, "Endgültig löschen", "G08DeleteRed"),
        ] as [(UIButton, String, String)] {
            btn.setTitle("  \(title)", for: .normal)
            btn.titleLabel?.font = AppTheme.futuraDemi(13.5)
            btn.setTitleColor(icon == "G08DeleteRed" ? .systemRed : AppTheme.ink, for: .normal)
            if let img = BlattwerkArtwork.fixed(icon, traits: traitCollection) {
                btn.setImage(img, for: .normal)
            }
            btn.addTarget(self, action: #selector(selectionActionTapped(_:)), for: .touchUpInside)
            selectionBar.addSubview(btn)
        }

        reloadItems()

        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { return nil }

    // MARK: - Daten

    private func reloadItems() {
        for (_, card) in itemCards { card.removeFromSuperview() }
        itemCards.removeAll()
        selectedIDs = []
        let items = PageTrashStore.shared.sortedItems
        emptyLabel.isHidden = !items.isEmpty
        for item in items {
            let card = TrashItemCard(item: item)
            card.onTap = { [weak self, weak card] in
                guard let self, let card else { return }
                self.itemTapped(card)
            }
            gridScroll.addSubview(card)
            itemCards[item.id] = card
        }
        setNeedsLayout()
        // V212 (#6): „Design und alle Animationen schrecklich" — Raster-Wechsel weich
        // einblenden statt hartem Pop.
        gridScroll.alpha = 0
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.gridScroll.alpha = 1
        }
    }

    // MARK: - Interaktion

    @objc private func backdropTapped(_ g: UITapGestureRecognizer) {
        // V211 (#6): eingebettet in den Settings — Klick daneben = Auswahl aufheben
        // (das Fenster selbst hat keinen eigenen Schließen-Knopf mehr, das macht der
        // GlassCloseButton des Settings-Headers).
        if selectionMode {
            selectionMode = false
            selectedIDs = []
            refreshSelectionChrome()
            setNeedsLayout()
        }
    }

    @objc private func selectTapped() {
        if !selectionMode {
            selectionMode = true
            selectedIDs = Set(PageTrashStore.shared.sortedItems.map { $0.id })
        } else {
            // Alle auswählen / abwählen umschalten.
            let all = Set(PageTrashStore.shared.sortedItems.map { $0.id })
            if selectedIDs.count == all.count {
                selectedIDs = []
            } else {
                selectedIDs = all
            }
        }
        refreshSelectionChrome()
    }

    @objc private func doneTapped() {
        selectionMode = false
        selectedIDs = []
        refreshSelectionChrome()
    }

    private func refreshSelectionChrome() {
        doneButton.isHidden = !selectionMode
        if selectionMode {
            let all = Set(PageTrashStore.shared.sortedItems.map { $0.id })
            selectButton.setTitle(selectedIDs.count == all.count ? "Alle abwählen" : "Alle auswählen",
                                  for: .normal)
        } else {
            selectButton.setTitle("Auswahl", for: .normal)
        }
        selectionBar.isHidden = !selectionMode || selectedIDs.isEmpty
        for (id, card) in itemCards {
            card.setSelectionVisible(selectionMode, selected: selectedIDs.contains(id))
        }
        setNeedsLayout()
    }

    private func itemTapped(_ card: TrashItemCard) {
        if selectionMode {
            if selectedIDs.contains(card.itemID) {
                selectedIDs.remove(card.itemID)
            } else {
                selectedIDs.insert(card.itemID)
            }
            refreshSelectionChrome()
            return
        }
        showActionPopup(for: [card.itemID])
    }

    private func showActionPopup(for ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let popup = TrashActionPopup(count: ids.count)
        popup.onRestore = { [weak self, weak popup] in
            popup?.dismissSelf()
            for id in ids { PageTrashStore.shared.restore(id: id) }
            self?.reloadItems()
            self?.refreshSelectionChrome()
        }
        popup.onMove = { [weak self, weak popup] in
            popup?.dismissSelf()
            self?.presentMoveModal(ids: ids)
        }
        popup.onPurge = { [weak self, weak popup] in
            popup?.dismissSelf()
            self?.confirmPurge(ids: ids)
        }
        panelClip.addSubview(popup)
        popup.frame = panelClip.bounds
        popup.presentSelf()
    }

    @objc private func selectionActionTapped(_ sender: UIButton) {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty else { return }
        if sender === restoreButton {
            for id in ids { PageTrashStore.shared.restore(id: id) }
            reloadItems()
            refreshSelectionChrome()
        } else if sender === moveButton {
            presentMoveModal(ids: ids)
        } else if sender === purgeButton {
            confirmPurge(ids: ids)
        }
    }

    /// „Bewegen öffnet das Bewegen Fenster mit ‚1 gelöschte Seite'".
    private func presentMoveModal(ids: [UUID]) {
        guard let firstID = ids.first, let item = PageTrashStore.shared.item(id: firstID) else { return }
        let preview = PageTemplateRenderer.previewImage(for: item.page.template,
                                                        boundingBox: CGSize(width: 80, height: 104))
        let modal = HomeMoveModalOverlay(mode: .pages(sourceDocumentID: item.documentID,
                                                      pageCount: ids.count,
                                                      previewImage: preview))
        modal.frame = bounds
        modal.singleItemName = ids.count == 1 ? "1 gelöschte Seite" : "\(ids.count) gelöschte Seiten"
        modal.onConfirmMovePages = { [weak self, weak modal] targetDocID in
            modal?.dismissAnimated {
                for id in ids { PageTrashStore.shared.move(id: id, toDocument: targetDocID) }
                self?.reloadItems()
                self?.refreshSelectionChrome()
            }
        }
        modal.onDismiss = { [weak modal] in
            modal?.dismissAnimated {}
        }
        addSubview(modal)
        modal.presentAnimated()
    }

    private func confirmPurge(ids: [UUID]) {
        guard let host = hostViewController() else {
            for id in ids { PageTrashStore.shared.purge(ids: [id]) }
            reloadItems()
            refreshSelectionChrome()
            return
        }
        let alert = UIAlertController(
            title: ids.count == 1 ? "Endgültig löschen?" : "\(ids.count) Seiten endgültig löschen?",
            message: "Diese Aktion kann nicht rückgängig gemacht werden.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Endgültig löschen", style: .destructive) { [weak self] _ in
            PageTrashStore.shared.purge(ids: ids)
            self?.reloadItems()
            self?.refreshSelectionChrome()
        })
        host.present(alert, animated: true)
    }

    private func hostViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let r = responder {
            if let vc = r as? UIViewController { return vc }
            responder = r.next
        }
        return window?.rootViewController
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let boundsW = bounds.width
        let boundsH = bounds.height
        // V211 (#6): Inhalt liegt FLACH in der Settings-Seite (kein eigenes Panel).
        let panelW = boundsW
        let panelH = boundsH
        panel.frame = bounds
        panelClip.frame = bounds

        let headerH: CGFloat = 56
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        selectButton.frame = CGRect(x: panelW - 14 - 110, y: (headerH - 38) * 0.5,
                                    width: 110, height: 38)
        doneButton.frame = CGRect(x: 14, y: (headerH - 38) * 0.5, width: 90, height: 38)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: panelW,
                                     height: 1.0 / max(1, traitCollection.displayScale))

        let barH: CGFloat = selectionBar.isHidden ? 0 : 64
        gridScroll.frame = CGRect(x: 0, y: headerH + 1, width: panelW,
                                  height: panelH - headerH - 1 - barH)
        selectionBar.frame = CGRect(x: 0, y: panelH - barH, width: panelW, height: barH)
        let btnW = panelW / 3
        restoreButton.frame = CGRect(x: 0, y: 0, width: btnW, height: barH)
        moveButton.frame = CGRect(x: btnW, y: 0, width: btnW, height: barH)
        purgeButton.frame = CGRect(x: btnW * 2, y: 0, width: btnW, height: barH)
        emptyLabel.frame = CGRect(x: 0, y: headerH + 40, width: panelW, height: 30)

        // Raster: so viele Spalten wie passen.
        let pad: CGFloat = 18
        let spacing: CGFloat = 16
        let availW = panelW - pad * 2
        let cols = max(1, Int((availW + spacing) / (Self.cardW + spacing)))
        let cellW = floor((availW - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH = Self.cardPreviewH + 34
        let items = PageTrashStore.shared.sortedItems
        for (i, item) in items.enumerated() {
            guard let card = itemCards[item.id] else { continue }
            let col = i % cols
            let row = i / cols
            card.frame = CGRect(x: pad + CGFloat(col) * (cellW + spacing),
                                y: pad + CGFloat(row) * (cellH + spacing),
                                width: cellW, height: cellH)
        }
        let rows = ceil(CGFloat(items.count) / CGFloat(cols))
        gridScroll.contentSize = CGSize(width: panelW, height: pad * 2 + rows * (cellH + spacing))
    }
}

// MARK: - Karte (Vorschau + Name)

final class TrashItemCard: UIControl {
    let itemID: UUID
    var onTap: (() -> Void)?

    private let previewBox = UIView()
    private let previewImage = UIImageView()
    private let nameLabel = UILabel()
    private let checkBadge = UIView()
    private let checkGlyph = UIImageView()

    init(item: TrashPageItem) {
        itemID = item.id
        super.init(frame: .zero)
        previewBox.backgroundColor = UIColor.black.withAlphaComponent(0.05)
        previewBox.layer.cornerRadius = 10
        previewBox.layer.cornerCurve = .continuous
        previewBox.clipsToBounds = true
        previewBox.isUserInteractionEnabled = false
        addSubview(previewBox)
        previewImage.contentMode = .scaleAspectFill
        previewImage.clipsToBounds = true
        previewBox.addSubview(previewImage)
        nameLabel.text = item.name
        nameLabel.font = AppTheme.futuraMedium(11)
        nameLabel.textColor = AppTheme.ink
        nameLabel.textAlignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)
        checkBadge.backgroundColor = AppTheme.penSelection
        checkBadge.layer.cornerRadius = 11
        checkBadge.isHidden = true
        // V211 (#6): Badge/Label fangen KEINE Touches ab („kann man nicht anklicken").
        checkBadge.isUserInteractionEnabled = false
        addSubview(checkBadge)
        checkGlyph.image = UIImage(systemName: "checkmark")
        checkGlyph.tintColor = .white
        checkGlyph.contentMode = .scaleAspectFit
        checkBadge.addSubview(checkGlyph)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)

        // Vorschau asynchron rendern (Vorlage + Ink) — wie die Notizbuch-Thumbnails.
        let strokes = item.page.strokes
        let template = item.page.template
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let img = PassivePageRenderer.render(strokes: strokes, template: template,
                                                 pixelSize: CGSize(width: 300, height: 224),
                                                 includeTemplate: true)
            DispatchQueue.main.async {
                self?.previewImage.image = img
            }
        }
    }

    required init?(coder: NSCoder) { return nil }

    func setSelectionVisible(_ visible: Bool, selected: Bool) {
        checkBadge.isHidden = !visible
        checkBadge.backgroundColor = selected ? AppTheme.penSelection : UIColor.black.withAlphaComponent(0.18)
        checkGlyph.isHidden = !selected
    }

    @objc private func tapped() {
        onTap?()
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.previewBox.backgroundColor = self.isHighlighted
                    ? UIColor.black.withAlphaComponent(0.11)
                    : UIColor.black.withAlphaComponent(0.05)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewBox.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                  height: bounds.height - 30)
        previewImage.frame = previewBox.bounds
        nameLabel.frame = CGRect(x: 0, y: bounds.height - 26, width: bounds.width, height: 22)
        checkBadge.frame = CGRect(x: bounds.width - 26, y: 6, width: 22, height: 22)
        checkGlyph.frame = checkBadge.bounds.insetBy(dx: 4, dy: 4)
    }
}

// MARK: - Aktions-Popup (3 Aktionen MIT BLATTWERK-ICONS)

final class TrashActionPopup: UIView {
    var onRestore: (() -> Void)?
    var onMove: (() -> Void)?
    var onPurge: (() -> Void)?

    private let card = UIView()
    private let summaryLabel = UILabel()

    init(count: Int) {
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(0.22)
        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.22
        card.layer.shadowRadius = 24
        card.layer.shadowOffset = CGSize(width: 0, height: 10)
        addSubview(card)
        summaryLabel.text = count == 1 ? "1 gelöschte Seite" : "\(count) gelöschte Seiten"
        summaryLabel.font = AppTheme.futuraDemi(13)
        summaryLabel.textColor = AppTheme.muted
        summaryLabel.textAlignment = .center
        card.addSubview(summaryLabel)
        for (title, icon, color, tag) in [
            ("Wiederherstellen", "B03ArrowLeftBlack", AppTheme.ink, 1),
            ("Bewegen", "B04MoveBookGreen", AppTheme.ink, 2),
            ("Endgültig löschen", "G08DeleteRed", UIColor.systemRed, 3),
        ] as [(String, String, UIColor, Int)] {
            let row = UIButton(type: .system)
            row.tag = tag
            row.setTitle("  \(title)", for: .normal)
            row.titleLabel?.font = AppTheme.futuraDemi(14)
            row.setTitleColor(color, for: .normal)
            row.contentHorizontalAlignment = .leading
            if let img = BlattwerkArtwork.fixed(icon, traits: traitCollection) {
                row.setImage(img, for: .normal)
            }
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            card.addSubview(row)
        }
    }

    required init?(coder: NSCoder) { return nil }

    func presentSelf() {
        // V211 (#6): App-Standard-Überblendung (Fade + 0.96 → 1, EaseOut).
        alpha = 0
        card.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        UIView.animate(withDuration: 0.20, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            self.alpha = 1
            self.card.transform = .identity
        }
    }

    func dismissSelf() {
        UIView.animate(withDuration: 0.14, animations: {
            self.alpha = 0
            self.card.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        }, completion: { _ in
            self.removeFromSuperview()
        })
    }

    @objc private func rowTapped(_ sender: UIButton) {
        switch sender.tag {
        case 1: onRestore?()
        case 2: onMove?()
        default: onPurge?()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let cardW: CGFloat = 300
        let rowH: CGFloat = 52
        let cardH: CGFloat = 44 + rowH * 3 + 12
        card.frame = CGRect(x: (bounds.width - cardW) * 0.5, y: (bounds.height - cardH) * 0.5,
                            width: cardW, height: cardH)
        summaryLabel.frame = CGRect(x: 16, y: 10, width: cardW - 32, height: 28)
        var y: CGFloat = 44
        for case let row as UIButton in card.subviews {
            row.frame = CGRect(x: 18, y: y, width: cardW - 36, height: rowH)
            y += rowH
        }
    }
}

/// V211 (#6): Scroll bricht Karten-Touches sauber ab (wie `MoveTreeScrollView`) — sonst
/// „Scrollen/Klicken auf den Karten tot".
private final class TrashGridScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is UIControl { return true }
        return super.touchesShouldCancel(in: view)
    }
}
