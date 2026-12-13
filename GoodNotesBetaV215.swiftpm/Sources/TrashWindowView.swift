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
    // V214 (#4): „Alle auswählen"-Knopf als echter Liquid-Glass-Button (Blattwerk-Icon),
    // OBEN neben den Optionen („ist zu weit unten", „Nichts sind Liquid Glass Buttons").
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

        // V214 (#4): Liquid-Glass-Buttons überall im Papierkorb.
        Self.applyLiquidGlass(to: selectButton, title: "Alle auswählen",
                              imageName: "B04SelectGreen", foreground: AppTheme.ink)
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)
        panelClip.addSubview(selectButton)

        Self.applyLiquidGlass(to: doneButton, title: "Fertig",
                              imageName: nil, foreground: AppTheme.penSelection)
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

        selectionBar.backgroundColor = .clear
        selectionBar.isHidden = true
        panelClip.addSubview(selectionBar)
        for (btn, title, icon) in [
            (restoreButton, "Wiederherstellen", "B03ArrowLeftBlack"),
            (moveButton, "Bewegen", "B04MoveBookGreen"),
            (purgeButton, "Endgültig löschen", "G08DeleteRed"),
        ] as [(UIButton, String, String)] {
            // V213 (#5a): Icons 22 pt aspektgetreu; V214 (#4) in Liquid Glass.
            btn.imageView?.contentMode = .scaleAspectFit
            // V214 (#4): „Nichts sind Liquid Glass Buttons" — die Options-Zeile ist Glas.
            Self.applyLiquidGlass(to: btn, title: title, imageName: icon,
                                  foreground: icon == "G08DeleteRed" ? .systemRed : AppTheme.ink)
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
    private static func trashIcon(_ name: String) -> UIImage? {
        guard let raw = BlattwerkArtwork.fixed(name, traits: UITraitCollection.current) else { return nil }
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

    /// V214 (#4): Liquid-Glass-Button-Style (`UIButton.Configuration.glass()` wie der
    /// GlassCloseButton) mit Blattwerk-Icon (22 pt) + Titel.
    static func applyLiquidGlass(to button: UIButton, title: String, imageName: String?,
                                 foreground: UIColor) {
        var img: UIImage? = imageName.flatMap { TrashWindowView.trashIcon($0) }
        if img == nil, let name = imageName, let sys = UIImage(systemName: name) {
            img = sys
        }
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var glass = UIButton.Configuration.glass()
            glass.title = title
            glass.image = img
            glass.imagePadding = 6
            glass.cornerStyle = .capsule
            glass.baseForegroundColor = foreground
            button.configuration = glass
            return
        }
        #endif
        var style = UIButton.Configuration.filled()
        style.title = title
        style.image = img
        style.imagePadding = 6
        style.cornerStyle = .capsule
        style.baseBackgroundColor = AppTheme.surface
        style.baseForegroundColor = foreground
        button.configuration = style
    }

    /// V214 (#4c): „Papierkorb Zustände werden beim wieder rein gehen nicht zurückgesetzt"
    /// — beim Wiedereintreten alles zurücksetzen + neu laden.
    func resetState() {
        selectionMode = false
        selectedIDs = []
        reloadItems()
        refreshSelectionChrome()
    }

    @objc private func backdropTapped(_ g: UITapGestureRecognizer) {
        // V214 (#4f): „auswahl hört auf aber trotzdem wird immer das popup gezeigt" —
        // Taps auf Karten/Buttons NICHT als Backdrop-Tap behandeln (der löschte sonst
        // den Auswahlmodus BEVOR die Karte ihren Tap bekam).
        var v: UIView? = hitTest(g.location(in: self), with: nil)
        while let cur = v {
            if cur is UIControl { return }
            v = cur.superview
        }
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
        let all = Set(entryOrder)
        // V215 (#5): Startzustand = rechts der Button „Auswählen" (nicht „Alle
        // auswählen"); im Auswahl-Modus heißt der linke Button „Alle auswählen"
        // (bzw. „Alle abwählen" wenn alles angehakt ist).
        selectButton.setTitle(!selectionMode
                              ? "Auswählen"
                              : (selectedIDs.count < all.count ? "Alle auswählen" : "Alle abwählen"),
                              for: .normal)
        selectionBar.isHidden = !selectionMode
        // V215 (#5): „Bewegen" ist im Auswahl-Modus IMMER da (App-typisch).
        moveButton.isHidden = false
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
        guard !ids.isEmpty, let host = hostViewController() else { return }
        let showsMove = ids.allSatisfy { entryIsNotebook[$0] != true }
        // V214 (#4a): ECHTES UIPopover (Sprechblase MIT Pfeil) — kein „Fenster im
        // Fenster". Wegklicken schließt NUR das Popover, Karten/Buttons bleiben unangetastet.
        let popup = TrashActionPopoverViewController(count: ids.count, showsMove: showsMove)
        popup.onRestore = { [weak self] in
            self?.restoreEntries(ids)
        }
        popup.onMove = { [weak self] in
            // V215 (#5): „Bewegen" für alle Auswahl-Typen.
            self?.presentMoveModal(ids: ids)
        }
        popup.onPurge = { [weak self] in
            self?.confirmPurge(ids: ids)
        }
        popup.popoverPresentationController?.sourceView = source
        popup.popoverPresentationController?.sourceRect = source.bounds
        popup.popoverPresentationController?.permittedArrowDirections = [.up, .down]
        host.present(popup, animated: true)
    }

    @objc private func selectionActionTapped(_ sender: UIButton) {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty else { return }
        if sender === restoreButton {
            restoreEntries(ids)
        } else if sender === moveButton {
            // V215 (#5): „Bewegen" funktioniert jetzt für Seiten UND Notizbücher.
            presentMoveModal(ids: ids)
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
        // V215 (#5): „Bewegen" gibt es jetzt IMMER — auch für Notizbücher
        // (Ordner-Auswahl wie im Home-Bewegen-Fenster).
        let notebookIDs = ids.filter { entryIsNotebook[$0] == true }
        if notebookIDs.count == ids.count {
            let modal = HomeMoveModalOverlay(mode: .notebooks(
                ids: notebookIDs, folderID: nil,
                singleItemName: notebookIDs.count == 1 ? "1 Notizbuch"
                    : "\(notebookIDs.count) Notizbücher"))
            modal.frame = bounds
            modal.onConfirmMoveNotebooks = { [weak self, weak modal] targetFolderID in
                modal?.dismissAnimated {
                    for id in notebookIDs {
                        DocumentLibraryStore.shared.restoreDocumentFromTrash(id: id)
                    }
                    DocumentLibraryStore.shared.moveDocuments(notebookIDs, to: targetFolderID)
                    self?.reloadItems()
                    self?.refreshSelectionChrome()
                }
            }
            modal.onDismiss = { [weak modal] in
                modal?.dismissAnimated {}
            }
            addSubview(modal)
            modal.presentAnimated()
            return
        }
        guard let firstID = ids.filter({ entryIsNotebook[$0] != true }).first,
              let item = PageTrashStore.shared.item(id: firstID) else { return }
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

        // V214 (#4e): „ist zu weit unten" — Auswahl-Button + Optionen OBEN in der
        // Kopfzeile (zwischen Settings-Zurück links und Settings-Kreuz rechts), als
        // Liquid-Glass-Kapseln; „die Optionen … oben neben ihm".
        let headerH: CGFloat = 62
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: panelW,
                                     height: 1.0 / max(1, traitCollection.displayScale))
        let rowY: CGFloat = 13
        let barH: CGFloat = 40
        let selW: CGFloat = 158
        // V215 (#5): Start = „Auswählen" RECHTS; Auswahl-Modus = „Alle auswählen"
        // LINKS, dann Wiederherstellen | Bewegen | Endgültig löschen, „Fertig" rechts.
        let selX: CGFloat = selectionMode ? 110 : (panelW - 52 - 8 - selW)
        selectButton.frame = CGRect(x: selX, y: rowY, width: selW, height: barH)
        doneButton.frame = CGRect(x: panelW - 52 - 8 - 76, y: rowY, width: 76, height: barH)
        let optX = 110 + selW + 10
        let barW = max(60, doneButton.frame.minX - 10 - optX)
        selectionBar.frame = CGRect(x: optX, y: rowY, width: barW, height: barH)
        let btnW = selectionBar.bounds.width / 3
        restoreButton.frame = CGRect(x: 0, y: 0, width: btnW, height: barH)
        moveButton.frame = CGRect(x: btnW, y: 0, width: btnW, height: barH)
        purgeButton.frame = CGRect(x: btnW * 2, y: 0, width: btnW, height: barH)
        let gridY = headerH + 12
        gridScroll.frame = CGRect(x: 0, y: gridY, width: panelW,
                                  height: max(60, panelH - gridY))
        emptyLabel.frame = CGRect(x: 0, y: gridY + 30, width: panelW, height: 30)

        // Raster: so viele Spalten wie passen.
        let pad: CGFloat = 18
        let spacing: CGFloat = 16
        let availW = panelW - pad * 2
        let cols = max(1, Int((availW + spacing) / (Self.cardW + spacing)))
        let cellW = floor((availW - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        // V215 (#5): „Raster höhenmäßig zusammengequetscht" — mehr Zellhöhe für
        // Vorschau + Namen.
        let cellH = Self.cardPreviewH + 46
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
    // V215 (#5): „Ankreuzen wie typische App-Checks" — der app-typische
    // SelectionCircleBadge (wie im Papier-/Umschlag-Fenster), kein eigener Badge.
    private let checkCircle = SelectionCircleBadge(style: .appTypicalCheck)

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
                                                 pixelSize: CGSize(width: 216, height: 300),
                                                 includeTemplate: true)
            DispatchQueue.main.async {
                self?.previewImage.image = img
            }
        }
    }

    private func commonCardSetup() {
        // V214 (#4e): „gelöschte Notizbücher und Seiten Karten sehen falsch aus …
        // falsches Verhältnis, keinen Hintergrund, keinen Schatten" — echte weiße
        // Karte mit Schatten, die Vorschau im richtigen Seitenverhältnis (A5-Porträt).
        backgroundColor = AppTheme.surface
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)
        previewBox.backgroundColor = UIColor.black.withAlphaComponent(0.04)
        previewBox.layer.cornerRadius = 8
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
        checkCircle.isHidden = true
        // V211 (#6): Badge/Label fangen KEINE Touches ab („kann man nicht anklicken").
        checkCircle.isUserInteractionEnabled = false
        addSubview(checkCircle)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { return nil }

    func setSelectionVisible(_ visible: Bool, selected: Bool) {
        checkCircle.isHidden = !visible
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
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        // A5-Porträt-Verhältnis (0,72) — Vorschau mittig über dem Namen.
        // V215 (#5): Box HÖHEN-getrieben (füllt die Zellhöhe, A5-Porträt 0,72) —
        // vorher breiten-getrieben = „zusammengequetscht".
        let boxH = min(bounds.height - 40, floor((bounds.width - 16) / 0.72))
        let boxW = floor(boxH * 0.72)
        previewBox.frame = CGRect(x: floor((bounds.width - boxW) * 0.5), y: 8,
                                  width: boxW, height: boxH)
        previewImage.frame = previewBox.bounds
        nameLabel.frame = CGRect(x: 4, y: 8 + boxH + 6,
                                 width: bounds.width - 8, height: bounds.height - (14 + boxH))
        checkCircle.frame = CGRect(x: bounds.width - 28, y: 8, width: 22, height: 22)
    }
}

// MARK: - Aktions-Popover (ECHTES iPadOS-UIPopover mit Pfeil, 3 Aktionen)

/// V214 (#4a): „weder Sprechblasen Fenster noch richtiges Fenster sondern im Fenster"
/// — JETZT ein echtes UIPopover (Sprechblase MIT Pfeil, systemseitig). Wegklicken
/// schließt NUR das Popover („nicht das andere auslösen") — UIKit-Standardverhalten.
final class TrashActionPopoverViewController: UIViewController {
    var onRestore: (() -> Void)?
    var onMove: (() -> Void)?
    var onPurge: (() -> Void)?

    private let count: Int
    private let showsMove: Bool

    init(count: Int, showsMove: Bool) {
        self.count = count
        // V215 (#5): „das Popup hat noch immer kein Bewegen-Option" — die Zeile ist
        // jetzt IMMER da.
        self.showsMove = true
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .popover
        preferredContentSize = CGSize(width: 300, height: 44 + 47 * 3 + 12)
    }

    required init?(coder: NSCoder) { fatalError("Use init(count:showsMove:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface

        let summaryLabel = UILabel()
        summaryLabel.text = count == 1 ? "1 gelöschte Seite" : "\(count) gelöschte Seiten"
        summaryLabel.font = AppTheme.futuraDemi(13)
        summaryLabel.textColor = AppTheme.muted
        summaryLabel.textAlignment = .center
        view.addSubview(summaryLabel)

        // V215 (#5): „immer noch kein richtiges Fenster der App" — die Zeilen sind
        // jetzt APP-TYPISCHE Optionen wie die Seitenleisten-Zeilen (RoundedActionButton
        // mit Icon + Label, volle Kapsel, getrennt durch Trennlinien) statt
        // Liquid-Glass-Kapseln, und „Bewegen" ist IMMER dabei.
        let rowH: CGFloat = 46
        let rowX: CGFloat = 12
        let rowW: CGFloat = 300 - 24
        let rows: [(String, String, UIColor, Int)] = [
            ("Wiederherstellen", "B03ArrowLeftBlack", AppTheme.ink, 1),
            ("Bewegen", "B04MoveBookGreen", AppTheme.ink, 2),
            ("Endgültig löschen", "G08DeleteRed", UIColor.systemRed, 3),
        ]
        var ry: CGFloat = 44
        for (index, entry) in rows.enumerated() {
            let (title, icon, color, tag) = entry
            let row = RoundedActionButton()
            row.tag = tag
            row.restingColor = .clear
            row.hoverSurfaceColor = UIColor.black.withAlphaComponent(0.05)
            row.pressedSurfaceColor = AppTheme.pressed
            row.layer.borderWidth = 0
            row.textLabel?.font = AppTheme.futuraDemi(15)
            row.textLabel?.textColor = color
            row.textLabel?.textAlignment = .left
            row.showsArrow = false
            row.usesFullPillCorners = true
            row.customCornerRadius = 22
            if let raw = BlattwerkArtwork.fixed(icon, traits: UITraitCollection.current) {
                let scaled = UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 22, height: 22))
                }.withRenderingMode(.alwaysOriginal)
                row.setImage(scaled, for: .normal)
            }
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            row.frame = CGRect(x: rowX, y: ry, width: rowW, height: rowH)
            view.addSubview(row)
            ry += rowH
            if index < rows.count - 1 {
                let divider = UIView()
                divider.backgroundColor = UIColor.black.withAlphaComponent(0.08)
                divider.isUserInteractionEnabled = false
                divider.frame = CGRect(x: rowX + 14, y: ry, width: rowW - 28, height: 1)
                view.addSubview(divider)
                ry += 1
            }
        }
        summaryLabel.frame = CGRect(x: 12, y: 8, width: 300 - 24, height: 28)
    }

    @objc private func rowTapped(_ sender: UIButton) {
        dismiss(animated: true) {
            switch sender.tag {
            case 1: self.onRestore?()
            case 2: self.onMove?()
            default: self.onPurge?()
            }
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
