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
    // V213 (#5c): „der auswählen Button soll so aussehen wie im Haupt Menü" — EXAKT die
    // `HomeLabeledIconButton` des Hauptmenüs (B04SelectGreen + Label).
    private let selectButton = HomeLabeledIconButton(assetName: "B04SelectGreen", title: "Auswählen")
    private let doneButton = UIButton(type: .system)
    private let headerDivider = UIView()
    private let gridScroll = TrashGridScrollView()
    private let emptyLabel = UILabel()
    /// Aktions-Leiste UNTEN (nur im Auswahlmodus) — 3 Aktionen MIT BLATTWERK-ICONS.
    private let selectionBar = UIView()
    private let restoreButton = UIButton(type: .system)
    private let moveButton = UIButton(type: .system)
    private let purgeButton = UIButton(type: .system)
    /// V213 (#5e): Reihenfolge + Art (Seite/Notizbuch) aller Papierkorb-Einträge.
    private var entryOrder: [UUID] = []
    private var entryIsNotebook: [UUID: Bool] = [:]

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

        // V213 (#5c): Auswahl-Button wie im Hauptmenü.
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
            // V213 (#5a): „die Buttons haben nur gedehnte Icons sollen aber auch Text
            // haben" — die 256-px-Blattwerk-PNGs wurden auf Button-Höhe gestreckt und
            // schoben den Text raus. Jetzt 22 pt aspektgetreu + Text daneben.
            if let img = trashIcon(icon) {
                btn.setImage(img, for: .normal)
            }
            btn.imageView?.contentMode = .scaleAspectFit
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

    /// V213 (#5a): Blattwerk-Icons aspektgetreu auf 22 pt (vorher naturgroß = „gedehnt").
    private func trashIcon(_ name: String) -> UIImage? {
        guard let raw = BlattwerkArtwork.fixed(name, traits: traitCollection) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { _ in
            raw.draw(in: CGRect(x: 0, y: 0, width: 22, height: 22))
        }.withRenderingMode(.alwaysOriginal)
    }

    private func reloadItems() {
        for (_, card) in itemCards { card.removeFromSuperview() }
        itemCards.removeAll()
        entryOrder = []
        entryIsNotebook = [:]
        selectedIDs = []
        // V213 (#5e): „Im Papierkorb landen keine Notizbücher" — gelöschte Notizbücher
        // erscheinen JETZT im Papierkorb (wiederherstellbar / endgültig löschbar),
        // zusammen mit den gelöschten Seiten.
        let pageItems = PageTrashStore.shared.sortedItems
        let notebookItems = DocumentLibraryStore.shared.documents
            .filter { $0.isTrashed }
            .sorted { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) }
        for item in pageItems {
            entryOrder.append(item.id)
            entryIsNotebook[item.id] = false
            let card = TrashItemCard(item: item)
            card.onTap = { [weak self, weak card] in
                guard let self, let card else { return }
                self.itemTapped(card)
            }
            gridScroll.addSubview(card)
            itemCards[item.id] = card
        }
        for doc in notebookItems {
            entryOrder.append(doc.id)
            entryIsNotebook[doc.id] = true
            let card = TrashItemCard(notebook: doc)
            card.onTap = { [weak self, weak card] in
                guard let self, let card else { return }
                self.itemTapped(card)
            }
            gridScroll.addSubview(card)
            itemCards[doc.id] = card
        }
        emptyLabel.isHidden = !entryOrder.isEmpty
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
            selectedIDs = Set(entryOrder)
        } else {
            // Alle auswählen / abwählen umschalten.
            let all = Set(entryOrder)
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
            let all = Set(entryOrder)
            selectButton.updateTitle(selectedIDs.count == all.count ? "Alle abwählen" : "Alle auswählen")
        } else {
            selectButton.updateTitle("Auswählen")
        }
        selectionBar.isHidden = !selectionMode || selectedIDs.isEmpty
        // V213 (#5d): „die Optionen falls sie da sind" — „Bewegen" gibt es nur für
        // Seiten (Notizbücher werden wiederhergestellt/gelöscht).
        moveButton.isHidden = selectedIDs.contains { entryIsNotebook[$0] == true }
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
        showActionPopup(for: [card.itemID], source: card)
    }

    private func showActionPopup(for ids: [UUID], source: UIView) {
        guard !ids.isEmpty else { return }
        // V213 (#5b): „die Auswahl ist ein billiges Fenster im Fenster in der Mitte,
        // kein sprechblasen Fenster wie bisher" — JETZT eine Sprechblase AN DER KARTE
        // (mit Pfeil, ohne Vollflächen-Dimmen) wie die anderen Kontext-Popovers.
        let showsMove = ids.allSatisfy { entryIsNotebook[$0] != true }
        let popup = TrashActionPopup(count: ids.count, showsMove: showsMove,
                                     sourceRect: source.convert(source.bounds, to: panelClip))
        popup.onRestore = { [weak self, weak popup] in
            popup?.dismissSelf()
            self?.restoreEntries(ids)
        }
        popup.onMove = { [weak self, weak popup] in
            popup?.dismissSelf()
            self?.presentMoveModal(ids: ids.filter { self?.entryIsNotebook[$0] != true })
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
            restoreEntries(ids)
        } else if sender === moveButton {
            presentMoveModal(ids: ids.filter { entryIsNotebook[$0] != true })
        } else if sender === purgeButton {
            confirmPurge(ids: ids)
        }
    }

    /// V213 (#5e): Wiederherstellen — Seiten in ihr Dokument, Notizbücher aus dem
    /// Papierkorb zurück ins Hauptmenü.
    private func restoreEntries(_ ids: [UUID]) {
        for id in ids {
            if entryIsNotebook[id] == true {
                DocumentLibraryStore.shared.restoreDocumentFromTrash(id: id)
            } else {
                PageTrashStore.shared.restore(id: id)
            }
        }
        reloadItems()
        refreshSelectionChrome()
    }

    /// V213 (#5e): Endgültig löschen — Seiten aus dem Seiten-Papierkorb, Notizbücher
    /// komplett (Dateien + Manifest + Reste).
    private func purgeEntries(_ ids: [UUID]) {
        let pageIDs = ids.filter { entryIsNotebook[$0] != true }
        let docIDs = ids.filter { entryIsNotebook[$0] == true }
        if !pageIDs.isEmpty { PageTrashStore.shared.purge(ids: pageIDs) }
        for id in docIDs { DocumentLibraryStore.shared.purgeDocumentPermanently(id: id) }
        reloadItems()
        refreshSelectionChrome()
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
            purgeEntries(ids)
            return
        }
        let alert = UIAlertController(
            title: ids.count == 1 ? "Endgültig löschen?" : "\(ids.count) Seiten endgültig löschen?",
            message: "Diese Aktion kann nicht rückgängig gemacht werden.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Endgültig löschen", style: .destructive) { [weak self] _ in
            self?.purgeEntries(ids)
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

        // V213 (#5c): „auswählen klappt nicht" — die Settings-Glas-Buttons (oben links
        // Zurück, oben rechts Kreuz) liegen ÜBER diesem View (`frame = bounds`) und
        // fraßen die Taps auf den Auswahl-Button. Die Aktions-Zeile liegt jetzt UNTER
        // dem Settings-Header; „die Optionen … oben neben ihm" = direkt NEBEN dem
        // Auswahl-Button wie im Hauptmenü.
        let headerH: CGFloat = 62
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: panelW,
                                     height: 1.0 / max(1, traitCollection.displayScale))
        let rowY = headerH + 10
        let selW = max(84, selectButton.preferredWidth)
        selectButton.frame = CGRect(x: 14, y: rowY, width: selW, height: 42)
        doneButton.frame = CGRect(x: panelW - 14 - 90, y: rowY, width: 90, height: 42)
        let optX = 14 + selW + 10
        let barH: CGFloat = 42
        let barW = max(60, (selectionMode ? panelW - 14 - 100 : panelW - 14) - optX)
        selectionBar.frame = CGRect(x: optX, y: rowY, width: barW, height: barH)
        let btnW = selectionBar.bounds.width / 3
        restoreButton.frame = CGRect(x: 0, y: 0, width: btnW, height: barH)
        moveButton.frame = CGRect(x: btnW, y: 0, width: btnW, height: barH)
        purgeButton.frame = CGRect(x: btnW * 2, y: 0, width: btnW, height: barH)
        let gridY = rowY + 42 + 12
        gridScroll.frame = CGRect(x: 0, y: gridY, width: panelW,
                                  height: max(60, panelH - gridY))
        emptyLabel.frame = CGRect(x: 0, y: gridY + 30, width: panelW, height: 30)

        // Raster: so viele Spalten wie passen.
        let pad: CGFloat = 18
        let spacing: CGFloat = 16
        let availW = panelW - pad * 2
        let cols = max(1, Int((availW + spacing) / (Self.cardW + spacing)))
        let cellW = floor((availW - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH = Self.cardPreviewH + 34
        for (i, entryID) in entryOrder.enumerated() {
            guard let card = itemCards[entryID] else { continue }
            let col = i % cols
            let row = i / cols
            card.frame = CGRect(x: pad + CGFloat(col) * (cellW + spacing),
                                y: pad + CGFloat(row) * (cellH + spacing),
                                width: cellW, height: cellH)
        }
        let rows = ceil(CGFloat(entryOrder.count) / CGFloat(cols))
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

    /// V213 (#5e): Notizbuch-Karte — Vorschau asynchron über den Bibliotheks-Thumbnail.
    init(notebook: HomeDocumentItem) {
        itemID = notebook.id
        super.init(frame: .zero)
        commonCardSetup()
        nameLabel.text = notebook.name
        DocumentLibraryStore.shared.loadThumbnail(for: notebook) { [weak self] _, img in
            self?.previewImage.image = img
        }
    }

    init(item: TrashPageItem) {
        itemID = item.id
        super.init(frame: .zero)
        commonCardSetup()
        nameLabel.text = item.name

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

    private func commonCardSetup() {
        previewBox.backgroundColor = UIColor.black.withAlphaComponent(0.05)
        previewBox.layer.cornerRadius = 10
        previewBox.layer.cornerCurve = .continuous
        previewBox.clipsToBounds = true
        previewBox.isUserInteractionEnabled = false
        addSubview(previewBox)
        previewImage.contentMode = .scaleAspectFill
        previewImage.clipsToBounds = true
        previewBox.addSubview(previewImage)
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
    private let arrow = UIView()
    private let summaryLabel = UILabel()
    private let sourceRect: CGRect
    private let showsMove: Bool
    private var rowButtons: [UIButton] = []

    /// V213 (#5b): Sprechblase AN der Karte — kein „Fenster im Fenster in der Mitte",
    /// kein Vollflächen-Dimmen; Tippen daneben schließt (wie die anderen Popovers).
    init(count: Int, showsMove: Bool, sourceRect: CGRect) {
        self.sourceRect = sourceRect
        self.showsMove = showsMove
        super.init(frame: .zero)
        backgroundColor = .clear
        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = AppTheme.border.cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.18
        card.layer.shadowRadius = 18
        card.layer.shadowOffset = CGSize(width: 0, height: 8)
        addSubview(card)
        arrow.backgroundColor = AppTheme.surface
        arrow.layer.borderWidth = 1
        arrow.layer.borderColor = AppTheme.border.cgColor
        addSubview(arrow)
        summaryLabel.text = count == 1 ? "1 gelöschte Seite" : "\(count) gelöschte Seiten"
        summaryLabel.font = AppTheme.futuraDemi(13)
        summaryLabel.textColor = AppTheme.muted
        summaryLabel.textAlignment = .center
        card.addSubview(summaryLabel)
        var rows: [(String, String, UIColor, Int)] = [
            ("Wiederherstellen", "B03ArrowLeftBlack", AppTheme.ink, 1),
        ]
        if showsMove {
            rows.append(("Bewegen", "B04MoveBookGreen", AppTheme.ink, 2))
        }
        rows.append(("Endgültig löschen", "G08DeleteRed", UIColor.systemRed, 3))
        for (title, icon, color, tag) in rows {
            let row = UIButton(type: .system)
            row.tag = tag
            row.setTitle("  \(title)", for: .normal)
            row.titleLabel?.font = AppTheme.futuraDemi(14)
            row.setTitleColor(color, for: .normal)
            row.contentHorizontalAlignment = .leading
            // V213 (#5a): Icons 22 pt aspektgetreu (vorher naturgroß/gestreckt).
            if let raw = BlattwerkArtwork.fixed(icon, traits: traitCollection) {
                let img = UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 22, height: 22))
                }.withRenderingMode(.alwaysOriginal)
                row.setImage(img, for: .normal)
            }
            row.imageView?.contentMode = .scaleAspectFit
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            card.addSubview(row)
            rowButtons.append(row)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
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

    @objc private func backdropTapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        if !card.frame.contains(p) { dismissSelf() }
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
        let cardW: CGFloat = 252
        let rowH: CGFloat = 48
        let cardH: CGFloat = 44 + rowH * CGFloat(rowButtons.count) + 8
        // Unter die Karte, sonst darüber; auf die Karte zentriert, an die Ränder geklemmt.
        var y = sourceRect.maxY + 12
        var arrowOnTop = true
        if y + cardH > bounds.height - 12 {
            y = sourceRect.minY - cardH - 12
            arrowOnTop = false
        }
        y = max(12, y)
        let x = min(max(12, sourceRect.midX - cardW / 2), max(12, bounds.width - cardW - 12))
        card.frame = CGRect(x: x, y: y, width: cardW, height: cardH)
        summaryLabel.frame = CGRect(x: 16, y: 10, width: cardW - 32, height: 28)
        var ry: CGFloat = 44
        for row in rowButtons {
            row.frame = CGRect(x: 18, y: ry, width: cardW - 36, height: rowH)
            ry += rowH
        }
        // Pfeil zeigt zur Quell-Karte (Wunschform aus der Eckenmaske geschnitten).
        let arrowW: CGFloat = 18
        let arrowH: CGFloat = 9
        let ax = min(max(x + 18, sourceRect.midX - arrowW / 2), x + cardW - arrowW - 18)
        let ay = arrowOnTop ? y - arrowH + 1 : y + cardH - 1
        arrow.frame = CGRect(x: ax, y: ay, width: arrowW, height: arrowH)
        let mask = CAShapeLayer()
        let path = UIBezierPath()
        if arrowOnTop {
            path.move(to: CGPoint(x: 0, y: arrowH))
            path.addLine(to: CGPoint(x: arrowW / 2, y: 0))
            path.addLine(to: CGPoint(x: arrowW, y: arrowH))
        } else {
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: arrowW / 2, y: arrowH))
            path.addLine(to: CGPoint(x: arrowW, y: 0))
        }
        path.close()
        mask.path = path.cgPath
        mask.fillColor = UIColor.white.cgColor
        arrow.layer.mask = mask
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
