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
    private let deselectAllButton = UIButton(type: .system)
    private let selectCheckButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let headerDivider = UIView()
    private let gridScroll = TrashGridScrollView()
    private let emptyLabel = UILabel()
    /// V221 (#7): Leer-Zustand — Glyph + Erklärzeile.
    private let emptyGlyphView = UIImageView()
    private let emptyCaptionLabel = UILabel()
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
    // V220 (#9): Lade-System für lange Papierkorb-Aktionen (Endgültig löschen /
    // Wiederherstellen / Bewegen) — V216-(#1)-Mechanismus aus dem Import-Flow:
    // sofort abgedunkelt + Spinner, > 3 s großes Lade-Fenster.
    private var trashLoadingDim: UIView?
    /// V222 (#5d): aktives Aktions-Bubble-Menü.
    private var trashActionMenu: TrashActionMenuView?
    private var trashLoadingWork: DispatchWorkItem?
    private var trashLoadingWindow: LoadingStatusWindowView?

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
        // V223 (#3): „Alle auswählen/Alle abwählen … und das Ankreuz-Icon haben".
        Self.applyLiquidGlass(to: selectButton, title: "Alle auswählen",
                              imageName: "checkmark.circle", foreground: AppTheme.ink)
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)
        deselectAllButton.addTarget(self, action: #selector(deselectAllTapped), for: .touchUpInside)
        selectCheckButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        selectCheckButton.backgroundColor = AppTheme.penSelection
        selectCheckButton.layer.cornerRadius = 12
        selectCheckButton.layer.cornerCurve = .continuous
        selectCheckButton.setImage(UIImage(systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)),
            for: .normal)
        selectCheckButton.tintColor = .white
        selectCheckButton.isHidden = true
        panelClip.addSubview(deselectAllButton)
        panelClip.addSubview(selectCheckButton)
        panelClip.addSubview(selectButton)

        Self.applyLiquidGlass(to: doneButton, title: "Fertig",
                              imageName: nil, foreground: AppTheme.penSelection)
        doneButton.isHidden = true
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        panelClip.addSubview(doneButton)

        headerDivider.backgroundColor = AppTheme.border
        // V223 (#3): „unter diesen Optionen soll keine zweite Trennlinie sein" — die
        // Settings-Seite hat bereits ihre eigene; die Papierkorb-Linie entfällt.
        headerDivider.isHidden = true
        panelClip.addSubview(headerDivider)

        // V211 (#6): „die Sachen im Papierkorb kann man nicht anklicken" — UIControl-
        // Touches brechen das Scrollen (touchesShouldCancel default = false bei UIControl)
        // UND das Check-Badge schluckte Klicks. Eigener Scroll + alles nicht-interaktiv
        // außer der Karte selbst.
        gridScroll.alwaysBounceVertical = true
        gridScroll.backgroundColor = .clear
        gridScroll.delaysContentTouches = false
        panelClip.addSubview(gridScroll)

        // V221 (#7): Leer-Zustand wie in der App — Glyph + Headline + Erklärzeile.
        emptyGlyphView.image = UIImage(systemName: "trash")
        emptyGlyphView.tintColor = AppTheme.muted.withAlphaComponent(0.55)
        emptyGlyphView.contentMode = .scaleAspectFit
        emptyGlyphView.isHidden = true
        panelClip.addSubview(emptyGlyphView)
        emptyLabel.text = "Der Papierkorb ist leer."
        emptyLabel.font = AppTheme.futuraDemi(15)
        emptyLabel.textColor = AppTheme.ink
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        panelClip.addSubview(emptyLabel)
        emptyCaptionLabel.text = "Gelöschte Seiten und Notizbücher erscheinen hier."
        emptyCaptionLabel.font = AppTheme.futuraMedium(12.5)
        emptyCaptionLabel.textColor = AppTheme.muted
        emptyCaptionLabel.textAlignment = .center
        emptyCaptionLabel.isHidden = true
        panelClip.addSubview(emptyCaptionLabel)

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
        emptyGlyphView.isHidden = !entryOrder.isEmpty
        emptyCaptionLabel.isHidden = !entryOrder.isEmpty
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

    /// V221 (#7): „Müll, überhaupt nicht zur App-Design — selbstständig tausendmal
    /// besser gestalten" — die V214/V218-Glaskapseln sind WEG. JETZT der app-eigene
    /// Karten-Stil wie in den anderen Fenstern (Papier/Import/Ordner-Erstellen):
    /// abgerundetes Rechteck (12 pt, continuous), `AppTheme.surface`, Haarlinien-Rand
    /// `AppTheme.border`, Blattwerk-Icon + einzeiliger Titel (`AppTheme.futuraMedium`),
    /// Druck-Zustand `AppTheme.pressed` — KEIN iOS-Glass, KEINE Kapseln.
    /// V222 (#5a): „Die oberen Buttons … alle einheitlich gestaltet. Die sind viel zu
    /// dünn. Alle sollten groß genug sein. Und alle sollten liquid Glas sein. Das hier
    /// ist keine Ecken." — ECHTES Liquid Glass (iOS 26 `glass()`), Kapsel OHNE Ecken,
    /// deutlich höher, Icon + Text, überall gleich.
    static func applyLiquidGlass(to button: UIButton, title: String, imageName: String?,
                                 foreground: UIColor) {
        applyLiquidGlass(to: button, title: title, imageName: imageName,
                         foreground: foreground, prominent: false)
    }

    static func applyLiquidGlass(to button: UIButton, title: String, imageName: String?,
                                 foreground: UIColor, prominent: Bool) {
        var img: UIImage? = imageName.flatMap { TrashWindowView.trashIcon($0) }
        if img == nil, let name = imageName, let sys = UIImage(systemName: name) {
            img = sys.withRenderingMode(.alwaysTemplate)
        }
        var cfg: UIButton.Configuration
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            cfg = prominent ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        } else {
            cfg = UIButton.Configuration.filled()
        }
        #else
        cfg = UIButton.Configuration.filled()
        #endif
        cfg.title = title
        cfg.image = img
        cfg.imagePadding = 7
        cfg.cornerStyle = .capsule
        cfg.baseForegroundColor = foreground
        cfg.baseBackgroundColor = prominent ? AppTheme.penSelection : AppTheme.surface
        cfg.titleTextAttributesTransformer = .init { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(12.5)
            return out
        }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 15, bottom: 11, trailing: 15)
        button.configuration = cfg
        button.isPointerInteractionEnabled = true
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
            // V216 (G4): Auswahlstart ist IMMER LEER. V218 (#13): „Massenlösch-Bug
            // noch da" — die zweite Funktion der Kapsel („alle auswählen"-Toggle) war
            // die Ursache: zweiter Tap = ALLE ausgewählt, der gewünschte Klick
            // DESELEKTIERT ihn → „Endgültig löschen" löschte ALLES AUSSER der Auswahl.
            // JETZT: die Kapsel betritt NUR den Auswahlmodus; die Karte tippen =
            // ankreuzen/abwählen (wie in der App), die grüne Häkchen-Karte = fertig.
            selectionMode = true
            selectedIDs = []
            HomePencilHaptics.tap(in: selectButton)
        } else {
            doneTapped()
        }
        refreshSelectionChrome()
    }

    @objc private func deselectAllTapped() {
        // V216 (G4): „Alle abwählen" — eigener Button, ganz links.
        selectedIDs = []
        refreshSelectionChrome()
    }

    @objc private func doneTapped() {
        selectionMode = false
        selectedIDs = []
        refreshSelectionChrome()
    }

    private func refreshSelectionChrome() {
        // V218 (#13): „der Auswählen-Button … viel zu breit … soll sich zu einer
        // Flüssigglas-Karte morphen wie bei Home mit einem grünen Häkchen … links
        // daneben Alle abwählen/Wiederherstellen/Bewegen/Endgültig löschen, alle
        // gleich breit … kein 3-zeiliges Textsystem … keine zweite Trennlinie." —
        // Die Zeile morpht mit Feder-Animation um.
        doneButton.isHidden = true
        // V222 (#5c): „Auswählen: Button soll sich vom Anfang an in den grünen Haken
        // Button verwandeln … nicht dass man es anklicken muss. Es soll sich direkt
        // umwandeln." — DER BUTTON morpht selbst (grün, prominentes Glas, Häkchen);
        // der separate Häkchen-Knopf entfällt.
        if selectionMode {
            // V223 (#3): „wenn man ihn anklickt, sollte er ein grüner Kreis werden,
            // sich verformen" — die Kapsel schrumpft zum Kreis (Layout: Breite = Höhe).
            Self.applyLiquidGlass(to: selectButton, title: "", imageName: nil,
                                  foreground: .white, prominent: true)
            selectButton.setImage(UIImage(systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)),
                for: .normal)
        } else {
            Self.applyLiquidGlass(to: selectButton, title: "Alle auswählen",
                                  imageName: "checkmark.circle", foreground: AppTheme.ink)
            selectButton.setImage(nil, for: .normal)
        }
        // V223 (#3): „links die vier Buttons, da stehen alle Texte in zwei Zeilen …
        // mach das auch besser" — kompaktere Innenabstände + max. zwei Zeilen.
        for b in [selectButton, deselectAllButton, restoreButton, moveButton, purgeButton] {
            guard var cfg = b.configuration else { continue }
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 9, bottom: 8, trailing: 9)
            cfg.imagePadding = 5
            b.configuration = cfg
            b.titleLabel?.numberOfLines = 2
            b.titleLabel?.textAlignment = .center
            b.titleLabel?.lineBreakMode = .byWordWrapping
        }
        selectButton.isHidden = false
        selectCheckButton.isHidden = true
        deselectAllButton.isHidden = !selectionMode
        // V223 (#3): „Abwählen und Auswählen soll Alle auswählen und Alle abwählen
        // heißen und das Ankreuz-Icon haben".
        Self.applyLiquidGlass(to: deselectAllButton, title: "Alle abwählen",
                              imageName: "checkmark.circle", foreground: AppTheme.ink)
        deselectAllButton.isEnabled = !selectedIDs.isEmpty
        deselectAllButton.alpha = selectedIDs.isEmpty ? 0.45 : 1
        // Optionen nur im Auswahl-Modus; KEINE zweite Trennlinie darunter (G4).
        selectionBar.isHidden = !selectionMode
        moveButton.isHidden = false
        restoreButton.isEnabled = !selectedIDs.isEmpty
        purgeButton.isEnabled = !selectedIDs.isEmpty
        moveButton.isEnabled = !selectedIDs.isEmpty
        restoreButton.alpha = selectedIDs.isEmpty ? 0.45 : 1
        purgeButton.alpha = selectedIDs.isEmpty ? 0.45 : 1
        moveButton.alpha = selectedIDs.isEmpty ? 0.45 : 1
        for (id, card) in itemCards {
            card.setSelectionVisible(selectionMode, selected: selectedIDs.contains(id))
        }
        // V218 (#13): „überall Animationen (Rutschen)" — die Options-Buttons gleiten
        // beim Öffnen des Auswahlmodus weich ein, die Karte morpht (Feder).
        setNeedsLayout()
        if !selectionMode {
            // V223 (#3): Zurück zum breiten „Alle auswählen"-Slot — ebenfalls weich.
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
        if selectionMode {
            let optionButtons = [deselectAllButton as UIView, restoreButton, moveButton, purgeButton]
            for v in optionButtons {
                v.transform = CGAffineTransform(translationX: -18, y: 0)
                v.alpha = 0
            }
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0.6,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                // V223 (#3): der Select-Slot morpht mit (Kapsel ↔ Kreis).
                self.layoutIfNeeded()
                for v in optionButtons {
                    v.transform = .identity
                    v.alpha = v === self.deselectAllButton && self.selectedIDs.isEmpty ? 0.45 : 1
                }
            }
            selectCheckButton.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            UIView.animate(withDuration: 0.30, delay: 0,
                           usingSpringWithDamping: 0.75, initialSpringVelocity: 0.8,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.selectCheckButton.transform = .identity
            }
        }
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

    /// V222 (#5d): „die Auswahl von einem Dokument ist definitiv nicht wie zum Beispiel
    /// das Lasso-Fenster, das Radiertyp-Fenster … Mach da ein viel besseres Fenster mit
    /// viel besseren Optionen, wie also so ein Fenster wie in der Seitenleiste, wenn man
    /// da den Pfeil nach unten bei einer Seite anklickt." — JETZT das app-eigene
    /// Bubble-Popover wie `SidebarPageMenuPopoverViewController`: gruppierte
    /// RoundedActionButton-Zeilen (46 pt, Icon + Label, Gruppen-Ecken) statt des
    /// Zentral-Alerts.
    private func showActionPopup(for ids: [UUID], source: UIView) {
        guard !ids.isEmpty else { return }
        trashActionMenu?.removeFromSuperview()
        let menu = TrashActionMenuView(ids: ids, showsMove: ids.allSatisfy { entryIsNotebook[$0] != true })
        menu.onSelect = { [weak self] in
            guard let self else { return }
            self.selectionMode = true
            self.selectedIDs = Set(ids)
            self.refreshSelectionChrome()
        }
        menu.onRestore = { [weak self] in self?.restoreEntries(ids) }
        menu.onMove = { [weak self] in self?.presentMoveModal(ids: ids) }
        menu.onPurge = { [weak self] in self?.confirmPurge(ids: ids) }
        menu.onDismiss = { [weak self] in
            self?.trashActionMenu?.removeFromSuperview()
            self?.trashActionMenu = nil
        }
        menu.present(in: self, from: source)
        trashActionMenu = menu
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
    /// V220 (#9): „Ladesystem: überall wo lange Aktionen (abgedunkelt + Spinner +
    /// > 3 s Lade-Screen)" — Dimmen + Spinner sofort, danach das große Lade-Fenster.
    /// Die Aktionen laufen CHUNKED (ein Eintrag pro Runloop-Tick) — so bleiben
    /// Spinner und Lade-Fenster während der Arbeit lebendig (kein Main-Thread-Block).
    private func beginTrashLoading(_ title: String) {
        endTrashLoading()
        let dim = UIView(frame: bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        addSubview(dim)
        bringSubviewToFront(dim)
        trashLoadingDim = dim
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.startAnimating()
        spinner.center = CGPoint(x: dim.bounds.midX, y: dim.bounds.midY)
        spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin,
                                    .flexibleTopMargin, .flexibleBottomMargin]
        dim.addSubview(spinner)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.trashLoadingDim != nil else { return }
            let win = LoadingStatusWindowView(frame: self.bounds, title: title,
                                              showsCloseButton: false)
            win.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            win.alpha = 0
            self.addSubview(win)
            self.bringSubviewToFront(win)
            win.beginSweeping()
            UIView.animate(withDuration: 0.2) { win.alpha = 1 }
            self.trashLoadingWindow = win
        }
        trashLoadingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func endTrashLoading() {
        trashLoadingWork?.cancel()
        trashLoadingWork = nil
        trashLoadingDim?.removeFromSuperview()
        trashLoadingDim = nil
        if let win = trashLoadingWindow {
            trashLoadingWindow = nil
            win.dismissView()
        }
    }

    private func restoreEntries(_ ids: [UUID]) {
        // V220 (#9): Lade-Overlay + ein Eintrag pro Runloop-Tick (Chunking).
        beginTrashLoading("Wird wiederhergestellt…")
        var remaining = ids
        func step() {
            guard let id = remaining.first else {
                reloadItems()
                refreshSelectionChrome()
                endTrashLoading()
                return
            }
            remaining.removeFirst()
            if entryIsNotebook[id] == true {
                DocumentLibraryStore.shared.restoreDocumentFromTrash(id: id)
            } else {
                PageTrashStore.shared.restore(id: id)
            }
            DispatchQueue.main.async { step() }
        }
        step()
    }

    /// V213 (#5e): Endgültig löschen — Seiten aus dem Seiten-Papierkorb, Notizbücher
    /// komplett (Dateien + Manifest + Reste).
    private func purgeEntries(_ ids: [UUID]) {
        let pageIDs = ids.filter { entryIsNotebook[$0] != true }
        let docIDs = ids.filter { entryIsNotebook[$0] == true }
        // V220 (#9): Lade-Overlay + Chunking — `purgeDocumentPermanently` löscht
        // Datei-Ordner SYNCHRON (für große Notizbücher = lange Aktion ohne Anzeige).
        beginTrashLoading("Wird gelöscht…")
        if !pageIDs.isEmpty { PageTrashStore.shared.purge(ids: pageIDs) }
        var remaining = docIDs
        func step() {
            guard let id = remaining.first else {
                reloadItems()
                refreshSelectionChrome()
                endTrashLoading()
                return
            }
            remaining.removeFirst()
            DocumentLibraryStore.shared.purgeDocumentPermanently(id: id)
            DispatchQueue.main.async { step() }
        }
        step()
    }

    /// „Bewegen öffnet das Bewegen Fenster mit ‚1 gelöschte Seite'".
    private func presentMoveModal(ids: [UUID]) {
        // V215 (#5): „Bewegen" gibt es jetzt IMMER — auch für Notizbücher
        // (Ordner-Auswahl wie im Home-Bewegen-Fenster).
        let notebookIDs = ids.filter { entryIsNotebook[$0] == true }
        if notebookIDs.count == ids.count {
            let modal = HomeMoveModalOverlay(mode: .libraryItems(
                folderIDs: [], documentIDs: Set(notebookIDs)))
            // V216 (G4): „hässliches Fenster-im-Fenster" — das Bewegen-Fenster ist
            // ein VOLLES App-Fenster über dem gesamten Bildschirm.
            if let win = window {
                modal.frame = win.bounds
                win.addSubview(modal)
            } else {
                modal.frame = bounds
                addSubview(modal)
            }
            modal.onConfirmMoveItems = { [weak self, weak modal] targetFolderID in
                modal?.dismissAnimated {
                    guard let self else { return }
                    // V220 (#9): Lade-Overlay + Chunking wie Wiederherstellen/Löschen.
                    self.beginTrashLoading("Wird bewegt…")
                    var remaining = notebookIDs
                    func step() {
                        guard let id = remaining.first else {
                            DocumentLibraryStore.shared.moveDocuments(Set(notebookIDs),
                                                                     toParent: targetFolderID)
                            self.reloadItems()
                            self.refreshSelectionChrome()
                            self.endTrashLoading()
                            return
                        }
                        remaining.removeFirst()
                        DocumentLibraryStore.shared.restoreDocumentFromTrash(id: id)
                        DispatchQueue.main.async { step() }
                    }
                    step()
                }
            }
            modal.onDismiss = { [weak modal] in
                modal?.dismissAnimated {}
            }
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
        // V216 (G4): volles App-Fenster (siehe oben).
        if let win = window {
            modal.frame = win.bounds
            win.addSubview(modal)
        } else {
            modal.frame = bounds
            addSubview(modal)
        }
        modal.singleItemName = ids.count == 1 ? "1 gelöschte Seite" : "\(ids.count) gelöschte Seiten"
        modal.onConfirmMovePages = { [weak self, weak modal] targetDocID in
            modal?.dismissAnimated {
                guard let self else { return }
                // V220 (#9): Lade-Overlay + Chunking wie Wiederherstellen/Löschen.
                self.beginTrashLoading("Wird bewegt…")
                var remaining = ids
                func step() {
                    guard let id = remaining.first else {
                        self.reloadItems()
                        self.refreshSelectionChrome()
                        self.endTrashLoading()
                        return
                    }
                    remaining.removeFirst()
                    // `move` ist @MainActor (ruft ensureDocumentParentExists auf) — dieser
                    // Chunk-Tick läuft garantiert auf Main (DispatchQueue.main).
                    MainActor.assumeIsolated {
                        PageTrashStore.shared.move(id: id, toDocument: targetDocID)
                    }
                    DispatchQueue.main.async { step() }
                }
                step()
            }
        }
        modal.onDismiss = { [weak modal] in
            modal?.dismissAnimated {}
        }
        modal.presentAnimated()
    }

    private func confirmPurge(ids: [UUID]) {
        // V216 (G4): echtes App-Warnfenster (HomeMenuStyleAlert) statt System-Alert.
        let alert = AppActionAlertView(
            title: ids.count == 1 ? "Endgültig löschen?" : "\(ids.count) Einträge endgültig löschen?",
            message: "Diese Aktion kann nicht rückgängig gemacht werden.",
            options: [
                .init(title: "Abbrechen", color: AppTheme.penSelection, action: nil),
                .init(title: "Endgültig löschen", color: .systemRed, isProminent: true) { [weak self] in
                    self?.purgeEntries(ids)
                }
            ])
        if let win = window {
            alert.present(in: win, completion: nil)
        } else {
            purgeEntries(ids)
        }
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
        let rowY: CGFloat = 11
        let barH: CGFloat = 44
        // V218 (#13): EINE Options-Zeile — [Abwählen][Wiederherstellen][Bewegen]
        // [Endgültig löschen] … [Auswählen/Häkchen-Karte]. ALLE Felder GLEICH breit,
        // einzeiliger Text mit Icon, KEINE zweite Trennlinie, „Auswählen" rechts aber
        // NICHT zu breit (fester, kompakter Slot).
        // V223 (#3): „Auswählen breiter … weiter rechts an den Rand … soll ein grüner
        // Kreis werden, sich verformen" — breiter Slot am rechten Rand; im Auswahl-
        // Modus morpht die Kapsel zum KREIS (Breite = Höhe).
        let selectSlotW: CGFloat = 172
        let selectW: CGFloat = selectionMode ? barH : selectSlotW
        selectButton.frame = CGRect(x: panelW - 16 - selectW, y: rowY,
                                    width: selectW, height: barH)
        selectCheckButton.frame = .zero
        doneButton.frame = .zero
        // Gleich breite Slots: Abwählen | Wiederherstellen | Bewegen | Endgültig löschen.
        let optX: CGFloat = 16
        let optW = max(60, (panelW - 16 - selectSlotW - 12) - optX)
        let slotW = floor(optW / 4)
        deselectAllButton.frame = CGRect(x: optX, y: rowY, width: slotW, height: barH)
        selectionBar.frame = CGRect(x: optX + slotW, y: rowY,
                                    width: slotW * 3, height: barH)
        restoreButton.frame = CGRect(x: 0, y: 0, width: slotW, height: barH)
        moveButton.frame = CGRect(x: slotW, y: 0, width: slotW, height: barH)
        purgeButton.frame = CGRect(x: slotW * 2, y: 0, width: slotW, height: barH)
        let gridY = headerH + 12
        gridScroll.frame = CGRect(x: 0, y: gridY, width: panelW,
                                  height: max(60, panelH - gridY))
        // V221 (#7): Leer-Zustand mittig im Rasterbereich (Glyph + Texte).
        let emptyCenterY = gridY + max(30, (panelH - gridY) * 0.5) - 70
        emptyGlyphView.frame = CGRect(x: (panelW - 52) * 0.5, y: emptyCenterY, width: 52, height: 52)
        emptyLabel.frame = CGRect(x: 0, y: emptyCenterY + 62, width: panelW, height: 24)
        emptyCaptionLabel.frame = CGRect(x: 0, y: emptyCenterY + 88, width: panelW, height: 20)

        // V223 (#3): „mach generell alles größer, und zwar drei Spalten" — 3 Spalten
        // mit größeren, leicht hochformatigen Feldern (mehr Platz für Vorschau + Name).
        let pad: CGFloat = 18
        let spacing: CGFloat = 16
        let availW = panelW - pad * 2
        let cols = 3
        let cellW = floor((availW - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH = floor(cellW * 1.12)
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
    private let checkCircle = SelectionCircleBadge()

    /// V213 (#5e): Notizbuch-Karte — Vorschau asynchron über den Bibliotheks-Thumbnail.
    init(notebook: HomeDocumentItem) {
        itemID = notebook.id
        super.init(frame: .zero)
        commonCardSetup()
        // V222 (#5e): „bei Notizbüchern … überall sollten sie abgerundet sein nur links
        // nicht … da darf es keine Abrundung links geben" — der Buchrücken (linke
        // Kante) bleibt FLACH, alle anderen Ecken rund.
        previewBox.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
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

    /// V218 (#13): grau-transparenter Hover/Klick-Overlay (normale Zustand = unsichtbar).
    private let highlightOverlay = UIView()

    private func commonCardSetup() {
        // V218 (#13): „kein weißer Hintergrund … kein Schatten wie momentan … grau
        // transparenter Hintergrund bei Hover/Klick OHNE Schatten" — die Karte liegt
        // FLACH im Fenster (transparent), Highlight = grau-transparentes Overlay.
        backgroundColor = .clear
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowOpacity = 0
        highlightOverlay.backgroundColor = UIColor.systemGray.withAlphaComponent(0.22)
        highlightOverlay.layer.cornerRadius = 12
        highlightOverlay.layer.cornerCurve = .continuous
        highlightOverlay.alpha = 0
        highlightOverlay.isUserInteractionEnabled = false
        addSubview(highlightOverlay)
        // V221 (#7): Vorschau = app-typische Karte — `AppTheme.surface`, Haarlinien-
        // Rand, 10 pt continuous Radius (vorher schwarzes 0.04-Grau ohne Rand).
        previewBox.backgroundColor = AppTheme.surface
        previewBox.layer.cornerRadius = 10
        previewBox.layer.cornerCurve = .continuous
        previewBox.layer.borderWidth = 1
        previewBox.layer.borderColor = AppTheme.border.cgColor
        previewBox.clipsToBounds = true
        previewBox.isUserInteractionEnabled = false
        addSubview(previewBox)
        previewImage.contentMode = .scaleAspectFill
        previewImage.clipsToBounds = true
        previewBox.addSubview(previewImage)
        nameLabel.font = AppTheme.futuraMedium(11.5)
        nameLabel.textColor = AppTheme.ink
        nameLabel.textAlignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.numberOfLines = 1
        addSubview(nameLabel)
        // V223 (#3): „KEIN Typ-Text (Seite/Notizbuch) unter den Einträgen".
        checkCircle.isHidden = true
        checkCircle.browseSelectedStyle = false
        checkCircle.respectsExternalHidden = true
        // V211 (#6): Badge/Label fangen KEINE Touches ab („kann man nicht anklicken").
        checkCircle.isUserInteractionEnabled = false
        addSubview(checkCircle)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { return nil }

    func setSelectionVisible(_ visible: Bool, selected: Bool) {
        // V215 (#5): app-typischer Check — SelectionCircleBadge wie im Papierfenster.
        // V222 (#5f): „Ankreuzen wird nicht mehr angezeigt" — ROOT CAUSE: der Badge
        // rendert ueber `isChecked`, gesetzt wurde aber `isSelected` (eigene Property
        // von UIControl ohne Wirkung). Ausserdem sitzt der Kreis NICHT oben rechts,
        // sondern mittig unten auf der Vorschau (wie ueberall in der App).
        checkCircle.isHidden = !visible
        checkCircle.isChecked = selected
        // V223 (#3): „statt einen grünen Rand beim Ankreuzen, mach den Hintergrund
        // grün gefärbt, wie bei den anderen Auswahlen" — grünes Hintergrund-Overlay.
        highlightOverlay.backgroundColor = selected
            ? AppTheme.penSelection.withAlphaComponent(0.24)
            : UIColor.systemGray.withAlphaComponent(0.22)
        highlightOverlay.alpha = selected ? 1 : 0
        previewBox.layer.borderWidth = 1
        previewBox.layer.borderColor = AppTheme.border.cgColor
    }

    @objc private func tapped() {
        onTap?()
    }

    override var isHighlighted: Bool {
        didSet {
            // V218 (#13): grau-transparenter Hover/Klick-Background OHNE Schatten,
            // im Normalzustand unsichtbar.
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.highlightOverlay.alpha = self.isHighlighted ? 1 : 0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightOverlay.frame = bounds
        // A5-Porträt-Verhältnis (0,72) — Vorschau mittig über dem Namen.
        // V223 (#3): „alles größer" — die Box füllt die größere Zelle, Name darunter.
        let boxH = min(bounds.height - 34, floor((bounds.width - 16) / 0.72))
        let boxW = floor(boxH * 0.72)
        previewBox.frame = CGRect(x: floor((bounds.width - boxW) * 0.5), y: 8,
                                  width: boxW, height: boxH)
        previewImage.frame = previewBox.bounds
        // V223 (#3): „Ankreuz-Haken mittig unten in der Vorschau" — der Badge-Frame
        // wird NACH `previewBox.frame` gesetzt; vorher las er das STALE Frame der
        // vorherigen Layout-Runde (Haken nie mittig unten).
        checkCircle.frame = CGRect(x: previewBox.frame.midX - 12,
                                   y: previewBox.frame.maxY - 30,
                                   width: 24, height: 24)
        let nameY = 8 + boxH + 6
        nameLabel.frame = CGRect(x: 4, y: nameY, width: bounds.width - 8, height: 18)
    }
}

// MARK: - Aktions-Popover (ECHTES iPadOS-UIPopover mit Pfeil, 3 Aktionen)

/// V214 (#4a): „weder Sprechblasen Fenster noch richtiges Fenster sondern im Fenster"
/// — JETZT ein echtes UIPopover (Sprechblase MIT Pfeil, systemseitig). Wegklicken
/// schließt NUR das Popover („nicht das andere auslösen") — UIKit-Standardverhalten.
/// V222 (#5d): App-eigenes Aktions-Menü wie die Seitenleisten-Seiten-Menüs
/// (`SidebarPageMenuPopoverViewController`): Karte (286 pt, `AppTheme.surface`,
/// continuous 22, Haarlinien-Rand), Kopfzeile und GRUPPIERTE Optionen mit
/// `RoundedActionButton` (46 pt, Icon + Label, Gruppen-Ecken) — kein UIPopover,
/// kein Zentral-Alert.
final class TrashActionMenuView: UIView {
    var onSelect: (() -> Void)?
    var onRestore: (() -> Void)?
    var onMove: (() -> Void)?
    var onPurge: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let dim = UIView()
    private let card = UIView()
    private let headerLabel = UILabel()
    private var rows: [(button: RoundedActionButton, action: () -> Void)] = []
    private let arrow = UIView()

    init(ids: [UUID], showsMove: Bool) {
        super.init(frame: .zero)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        dim.isUserInteractionEnabled = true
        addSubview(dim)
        let tap = UITapGestureRecognizer(target: self, action: #selector(dimTapped))
        dim.addGestureRecognizer(tap)

        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = AppTheme.border.cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.18
        card.layer.shadowRadius = 24
        card.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(card)

        headerLabel.text = ids.count == 1 ? "Was möchtest du tun?" : "\(ids.count) Einträge"
        headerLabel.font = AppTheme.futuraDemi(13)
        headerLabel.textColor = AppTheme.muted
        headerLabel.textAlignment = .center
        card.addSubview(headerLabel)

        arrow.backgroundColor = AppTheme.surface
        arrow.layer.borderWidth = 1
        arrow.layer.borderColor = AppTheme.border.cgColor
        addSubview(arrow)

        var entries: [(String, String, String, UIColor, () -> Void)] = [
            ("Auswählen", "B04SelectGreen", "checkmark.circle", AppTheme.ink, { [weak self] in self?.onSelect?() }),
            ("Wiederherstellen", "B03ArrowLeftBlack", "arrow.uturn.backward", AppTheme.ink, { [weak self] in self?.onRestore?() }),
        ]
        if showsMove {
            entries.append(("Bewegen", "B04MoveBookGreen", "folder", AppTheme.ink, { [weak self] in self?.onMove?() }))
        }
        entries.append(("Endgültig löschen", "G08DeleteRed", "trash", .systemRed, { [weak self] in self?.onPurge?() }))

        for (i, entry) in entries.enumerated() {
            let (title, asset, fallback, color, action) = entry
            let row = RoundedActionButton()
            row.restingColor = .clear
            row.hoverSurfaceColor = AppTheme.modeRest
            row.pressedSurfaceColor = AppTheme.pressed
            row.layer.borderWidth = 0
            row.setLabel(title, color: color)
            row.showsArrow = false
            row.usesFullPillCorners = false
            row.customCornerRadius = 22
            if let raw = BlattwerkArtwork.fixed(asset, traits: UITraitCollection.current) {
                let scaled = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
                }.withRenderingMode(.alwaysOriginal)
                row.setLeadingIcon(scaled)
            } else if let sys = UIImage(systemName: fallback,
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)) {
                row.setLeadingIcon(sys.withRenderingMode(.alwaysTemplate))
            }
            if i == 0 {
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if i == entries.count - 1 {
                row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                row.layer.maskedCorners = []
            }
            row.tag = 100 + i
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            card.addSubview(row)
            rows.append((row, action))
        }
    }

    required init?(coder: NSCoder) { return nil }

    func present(in host: UIView, from source: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        layoutCard(near: source)
        card.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        card.alpha = 0
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.78, initialSpringVelocity: 0.7,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.card.transform = .identity
            self.card.alpha = 1
        }
    }

    private func layoutCard(near source: UIView) {
        let rowH: CGFloat = 46
        let w: CGFloat = 286
        let gap: CGFloat = 10
        let h = 20 + 28 + gap + CGFloat(rows.count) * rowH + 10
        let src = source.convert(source.bounds, to: self)
        var x = src.midX - w / 2
        x = max(12, min(bounds.width - w - 12, x))
        var y = src.maxY + 14
        if y + h > bounds.height - 12 {
            y = max(12, src.minY - h - 14)
            arrow.transform = CGAffineTransform(rotationAngle: .pi)
        }
        card.frame = CGRect(x: x, y: y, width: w, height: h)
        headerLabel.frame = CGRect(x: 12, y: 8, width: w - 24, height: 28)
        var ry = 20 + 28 + gap
        for (row, _) in rows {
            row.frame = CGRect(x: 12, y: ry, width: w - 24, height: rowH)
            ry += rowH
        }
        let arrowW: CGFloat = 18
        var arrowFrame = CGRect(x: min(max(card.frame.midX - arrowW / 2, 8), bounds.width - arrowW - 8),
                                y: card.frame.minY - 7, width: arrowW, height: 8)
        if arrow.transform != .identity {
            arrowFrame.origin.y = card.frame.maxY - 1
        }
        arrow.frame = arrowFrame
    }

    @objc private func dimTapped() {
        onDismiss?()
    }

    @objc private func rowTapped(_ sender: UIButton) {
        let idx = sender.tag - 100
        let action: () -> Void = rows.indices.contains(idx) ? rows[idx].action : {}
        onDismiss?()
        action()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dim.frame = bounds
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


// MARK: - V216 (G4): Echtes App-Warnfenster
// Weiße, abgerundete Karte mit farbigen Aktions-Zeilen (wie die App-Fenster der App),
// korrekte Ein-/Ausblend-Animation statt System-Alert/„Fenster im Fenster".
final class AppActionAlertView: UIView {
    struct AlertButton {
        let title: String
        let color: UIColor
        let isProminent: Bool
        let action: (() -> Void)?
        init(title: String, color: UIColor, isProminent: Bool = false,
             action: (() -> Void)?) {
            self.title = title
            self.color = color
            self.isProminent = isProminent
            self.action = action
        }
    }

    private let dimView = UIView()
    private let card = UIView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let options: [AlertButton]
    private var onDone: (() -> Void)?

    init(title: String, message: String?, options: [AlertButton]) {
        self.options = options
        super.init(frame: .zero)
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        dimView.alpha = 0
        addSubview(dimView)
        card.backgroundColor = .white
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.18
        card.layer.shadowRadius = 28
        card.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(card)
        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(17.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        card.addSubview(titleLabel)
        messageLabel.text = message
        messageLabel.font = AppTheme.futuraMedium(13.5)
        messageLabel.textColor = AppTheme.muted
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 4
        messageLabel.isHidden = (message ?? "").isEmpty
        card.addSubview(messageLabel)
        for (i, opt) in options.enumerated() {
            let btn = UIButton(type: .system)
            btn.tag = 100 + i
            btn.setTitle(opt.title, for: .normal)
            btn.titleLabel?.font = AppTheme.futuraDemi(opt.isProminent ? 15.5 : 15)
            btn.setTitleColor(opt.color, for: .normal)
            btn.backgroundColor = opt.isProminent
                ? opt.color.withAlphaComponent(0.09)
                : .clear
            btn.layer.cornerRadius = 12
            btn.addTarget(self, action: #selector(optionTapped(_:)), for: .touchUpInside)
            card.addSubview(btn)
        }
    }

    required init?(coder: NSCoder) { return nil }

    func present(in host: UIView, completion: (() -> Void)? = nil) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        layoutIfNeeded()
        card.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        card.alpha = 0
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.82, initialSpringVelocity: 0.6) {
            self.dimView.alpha = 1
            self.card.transform = .identity
            self.card.alpha = 1
        } completion: { _ in
            completion?()
        }
    }

    @objc private func optionTapped(_ sender: UIButton) {
        let idx = sender.tag - 100
        guard options.indices.contains(idx) else { return }
        dismiss { [options] in
            options[idx].action?()
        }
    }

    private func dismiss(_ then: @escaping () -> Void) {
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
            self.dimView.alpha = 0
            self.card.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            self.card.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            then()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dimView.frame = bounds
        let cardW = min(320, bounds.width - 56)
        let titleH: CGFloat = 24
        let msgH: CGFloat = messageLabel.isHidden ? 0 : 40
        let btnH: CGFloat = 46
        let btnGap: CGFloat = 8
        let padY: CGFloat = 22
        let cardH = padY + titleH + (msgH > 0 ? 8 + msgH : 0) + 16
            + CGFloat(options.count) * btnH + CGFloat(options.count - 1) * btnGap + 16
        card.frame = CGRect(x: round((bounds.width - cardW) * 0.5),
                            y: round((bounds.height - cardH) * 0.5),
                            width: cardW, height: cardH)
        var y: CGFloat = padY
        titleLabel.frame = CGRect(x: 18, y: y, width: cardW - 36, height: titleH)
        y += titleH
        if msgH > 0 {
            y += 8
            messageLabel.frame = CGRect(x: 22, y: y, width: cardW - 44, height: msgH)
            y += msgH
        }
        y += 16
        for (i, _) in options.enumerated() {
            guard let btn = card.viewWithTag(100 + i) as? UIButton else { continue }
            btn.frame = CGRect(x: 16, y: y, width: cardW - 32, height: btnH)
            y += btnH + btnGap
        }
    }
}
