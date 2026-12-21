import UIKit

// V210 (#6): Papierkorb-Fenster (Einstellungen → „Papierkorb", unter „Anderes",
// über „Hilfe"). Raster aller gelöschten Seiten (Vorschau + Name), NICHT öffnbar.
// Klick auf eine Karte → „Wiederherstellen" / „Bewegen" / „Endgültig löschen" MIT
// BLATTWERK-ICONS. Endgültig löschen MIT Bestätigung. Bewegen öffnet das
// Bewegen-Fenster mit „1 gelöschte Seite". Oben rechts Auswahl-Button (im Auswahl-
// Modus: Alle auswählen/abwählen) + dieselben 3 Aktionen für die Auswahl.
// Sortierung nach Löschzeit (neueste zuerst).

final class TrashWindowView: UIView, UIScrollViewDelegate {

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
    // V225 (#1b): Echte Sprechblase statt der eigenen Menü-Karte.
    private var trashActionBubble: AccessoryBubble?
    private var trashActionPanel: TrashActionBubblePanel?
    private var trashActionCatcher: UIView?
    private weak var trashActionSource: UIView?
    /// V231 (#1): Host der Auswahl-Blase — das (ungeclippte) Fenster selbst,
    /// damit die Blase über dem Einstellungen-Fenster liegt statt darin
    /// vom 24-pt-Rand der Settings-Panel geclippt zu werden.
    private var trashActionHost: UIView?
    private var trashLoadingWork: DispatchWorkItem?
    private var trashLoadingWindow: LoadingStatusWindowView?

    private static let cardW: CGFloat = 150
    private static let cardPreviewH: CGFloat = 112
    /// V227 (#2): Scroll-Position über einen kompletten Settings-Neuaufbau hinweg
    /// merken (das Overlay + diese View werden beim Schließen neu erzeugt) —
    /// bewusst nur In-Memory wie die anderen UI-Zustände, kein Dauer-Speicher.
    private static var rememberedScrollOffsetY: CGFloat = 0
    private static var hasRememberedScrollOffset = false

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
        Self.applyLiquidGlass(to: selectButton, title: "Auswählen",
                              imageName: "B04SelectGreen", foreground: AppTheme.ink)
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)
        Self.applyLiquidGlass(to: deselectAllButton, title: "Alle auswählen",
                              imageName: "B04SelectGreen", foreground: AppTheme.ink)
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
        gridScroll.delegate = self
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
        for btn in [restoreButton, moveButton, purgeButton] {
            btn.addTarget(self, action: #selector(selectionActionTapped(_:)), for: .touchUpInside)
            selectionBar.addSubview(btn)
        }
        applySelectionBarIcons()

        reloadItems()

        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { return nil }

    /// V231 (#1): Auswahl-Icons frisch aufbauen — der Wiederherstellen-Pfeil
    /// ist im Dark Mode WEISS (vorher wurde das schwarze Icon im Dark Mode auf
    /// dunklem Grund falsch gefärbt dargestellt).
    private func applySelectionBarIcons() {
        // V238 (#6): Wiederherstellen-Icon in Blattwerk-Farbe (beide Modi).
        let arrow = "B01WiederherstellenGruen"
        for (btn, title, icon) in [
            (restoreButton, "Wiederherstellen", arrow),
            (moveButton, "Bewegen", "B04MoveBookGreen"),
            (purgeButton, "Endgültig löschen", "G08DeleteRed"),
        ] as [(UIButton, String, String)] {
            // V213 (#5a): Icons 22 pt aspektgetreu; V214 (#4) in Liquid Glass.
            btn.imageView?.contentMode = .scaleAspectFit
            // V214 (#4): „Nichts sind Liquid Glass Buttons" — die Options-Zeile ist Glas.
            Self.applyLiquidGlass(to: btn, title: title, imageName: icon,
                                  foreground: icon == "G08DeleteRed" ? .systemRed : AppTheme.ink)
        }
    }

    deinit {
        closeActionBubble(animated: false)
        Self.rememberedScrollOffsetY = max(0, gridScroll.contentOffset.y)
        Self.hasRememberedScrollOffset = true
    }

    // V231 (#1): Verliert die View ihr Fenster (Settings geschlossen), darf
    // die im Fenster gehostete Auswahl-Blase nicht als Waisenkind zurückbleiben.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            closeActionBubble(animated: false)
        }
    }

    // V231 (#1): Dark-Mode-Wechsel — Wiederherstellen-Pfeil schwarz↔weiß tauschen.
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle {
            applySelectionBarIcons()
            refreshSelectionChrome()
        }
    }

    /// V227 (#2): Scroll-Position fürs Wiederöffnen festhalten (s. o.).
    private func persistScrollOffset() {
        Self.rememberedScrollOffsetY = max(0, gridScroll.contentOffset.y)
        Self.hasRememberedScrollOffset = true
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if scrollView === gridScroll, !decelerate { persistScrollOffset() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === gridScroll { persistScrollOffset() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if scrollView === gridScroll { persistScrollOffset() }
    }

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
        // V228 (#1): „Papierkorb merkt sich Scroll-Position/Zustand beim
        // Wieder-Reingehen" — JETZT voller Reset: Auswahl-Modus aus, keine
        // Auswahl (Badges + Grün-Highlights weg), frische Karten und Scroll
        // ganz oben. Die V227-Wiederherstellung der alten Scroll-Position
        // (inkl. statisch gemerktem Offset über Overlay-Instanzen hinweg)
        // ist entfernt — gemerkte Offsets werden verworfen statt restauriert.
        selectionMode = false
        selectedIDs = []
        reloadItems()
        refreshSelectionChrome()
        setNeedsLayout()
        layoutIfNeeded()
        gridScroll.contentOffset = .zero
        Self.rememberedScrollOffsetY = 0
        Self.hasRememberedScrollOffset = false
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

    /// V224 (#1): letzter Chrome-Modus — nur echte Modus-WECHSEL animieren.
    private var lastChromeMode: Bool? = nil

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
        // V224 (#1): Toggle wie auf dem Home-Bildschirm: erst alles, dann wieder nichts.
        HomePencilHaptics.tap(in: deselectAllButton)
        let total = entryOrder.count
        if total > 0 && selectedIDs.count == total {
            selectedIDs = []
        } else {
            selectedIDs = Set(entryOrder)
        }
        refreshSelectionChrome()
    }

    @objc private func doneTapped() {
        selectionMode = false
        selectedIDs = []
        refreshSelectionChrome()
    }

    private func refreshSelectionChrome() {
        // V224 (#1): (a) Button heisst jetzt "Auswählen" mit dem Home-Auswahl-Icon,
        // (b) links ein echter "Alle auswählen/abwählen"-Toggle (funktioniert),
        // (c) die Buttons rutschen NUR noch beim Modus-Wechsel (vorher neu bei jedem
        //     Ankreuzen, weil die Enter-Animation jedes Mal lief UND die Glas-Configs
        //     bei jedem Klick neu gebaut wurden),
        // (d) Aktionen erst bei Auswahl aktiv, (e) der Häkchen-Knopf ist weiss auf grün.
        doneButton.isHidden = true
        let modeChanged = (lastChromeMode != selectionMode)
        lastChromeMode = selectionMode

        if modeChanged {
            if selectionMode {
                Self.applyLiquidGlass(to: selectButton, title: "", imageName: nil,
                                      foreground: .white, prominent: true)
                let check = UIImage(systemName: "checkmark",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))?
                    .withRenderingMode(.alwaysTemplate)
                selectButton.setImage(check, for: .normal)
                selectButton.tintColor = .white
            } else {
                Self.applyLiquidGlass(to: selectButton, title: "Auswählen",
                                      imageName: "B04SelectGreen", foreground: AppTheme.ink)
                selectButton.setImage(nil, for: .normal)
                selectButton.tintColor = AppTheme.ink
            }
            // V223 (#3): kompakte Innenabstände, max. zwei Zeilen.
            for b in [selectButton, deselectAllButton, restoreButton, moveButton, purgeButton] {
                guard var cfg = b.configuration else { continue }
                cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 9, bottom: 8, trailing: 9)
                cfg.imagePadding = 5
                b.configuration = cfg
                b.titleLabel?.numberOfLines = 2
                b.titleLabel?.textAlignment = .center
                b.titleLabel?.lineBreakMode = .byWordWrapping
            }
        }
        selectButton.isHidden = false
        selectCheckButton.isHidden = true

        // Toggle links: Titel schaltet, Glas/Frame bleiben fest.
        deselectAllButton.isHidden = !selectionMode
        let total = entryOrder.count
        let allSelected = total > 0 && selectedIDs.count == total
        deselectAllButton.setTitle(allSelected ? "Alle abwählen" : "Alle auswählen", for: .normal)
        deselectAllButton.isEnabled = selectionMode && total > 0
        deselectAllButton.alpha = (selectionMode && total > 0) ? 1 : 0.45

        // Optionen erst bei Auswahl aktiv (klar sichtbar deaktiviert).
        selectionBar.isHidden = !selectionMode
        moveButton.isHidden = false
        for b in [restoreButton, moveButton, purgeButton] {
            b.isEnabled = !selectedIDs.isEmpty
            b.alpha = selectedIDs.isEmpty ? 0.45 : 1
        }
        for (id, card) in itemCards {
            card.setSelectionVisible(selectionMode, selected: selectedIDs.contains(id))
        }

        setNeedsLayout()
        if modeChanged {
            if !selectionMode {
                UIView.animate(withDuration: 0.26, delay: 0,
                               usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.layoutIfNeeded()
                }
            } else {
                let optionButtons = [self.deselectAllButton as UIView, self.restoreButton,
                                     self.moveButton, self.purgeButton]
                for v in optionButtons {
                    v.transform = CGAffineTransform(translationX: -18, y: 0)
                    v.alpha = 0
                }
                UIView.animate(withDuration: 0.34, delay: 0,
                               usingSpringWithDamping: 0.82, initialSpringVelocity: 0.6,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.layoutIfNeeded()
                    for v in optionButtons {
                        v.transform = .identity
                        let isAction = (v === self.restoreButton || v === self.moveButton
                                        || v === self.purgeButton)
                        v.alpha = (isAction && self.selectedIDs.isEmpty) ? 0.45 : 1
                    }
                }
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

    /// V222 (#5d) / V225 (#1b): „So ein Fenster existiert nirgendswo in der App. Es soll
    /// aussehen wie die Sprachblasen Fenster (wie zum Beispiel das Seitenleisten Seitenmenü).
    /// Mach genau so" — JETZT die ECHTE Sprechblase: `AccessoryBubble` mit Zeiger zur
    /// angeklickten Karte, darin ein `BubbleHostedPanel` im 1:1-Stil von
    /// `SidebarPageMenuPopoverViewController` (gruppierte `RoundedActionButton`-Zeilen,
    /// 46 pt, Icon + Label, Gruppen-Ecken, Haarlinien-Trenner, 10 pt Gruppenlücken).
    /// Intro exakt wie `showPenPanel`: alpha 0 + scale 0.82 → Spring 0.28/0.79.
    /// Tippen außerhalb schließt NUR das Menü.
    private func showActionPopup(for ids: [UUID], source: UIView) {
        guard !ids.isEmpty else { return }
        closeActionBubble(animated: false)
        // V227 (#2): „Bei Notizbüchern auch die Option Bewegen" — „Bewegen" gilt
        // für Seiten UND Notizbücher (reine wie gemischte Auswahl);
        // `presentMoveModal` verzweigt selbst (Seiten → Notizbücher sequenziell).
        let panel = TrashActionBubblePanel(ids: ids, showsMove: true)
        panel.onRestore = { [weak self] in self?.restoreEntries(ids) }
        panel.onMove = { [weak self] in self?.presentMoveModal(ids: ids) }
        panel.onPurge = { [weak self] in self?.confirmPurge(ids: ids) }
        panel.onBubbleDismiss = { [weak self] in self?.closeActionBubble(animated: true) }
        panel.onBubbleSizeChange = { [weak self] in self?.layoutActionBubble(animated: true) }

        let bubble = AccessoryBubble(frame: .zero)
        // V226 (#1): Bubble-Choreografie 1:1 aus `showPenPanel` — KEIN
        // VC-Containment mehr (das Panel ist ein reines UIView), erst
        // Anchor/Transform-Reset, dann Inhalt, dann Layout bei Identity.
        bubble.layer.removeAllAnimations()
        bubble.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        bubble.transform = .identity
        bubble.clipsContentToBody = true
        bubble.isUserInteractionEnabled = true
        bubble.contentView.contentInsetAdjustmentBehavior = .never
        bubble.contentView.contentOffset = .zero
        bubble.contentView.addSubview(panel)

        // V231 (#1): „Auswahl soll über das Einstellungen-Fenster gehen; der
        // Rand drückt die Auswahl nach innen" — Blase + Catcher hängen jetzt
        // im Fenster-Host (über der Settings-Panel), nicht mehr in dieser
        // View innerhalb der geclippten Panel (Radius 24).
        let host = window ?? self
        trashActionHost = host
        let catcher = UIView(frame: host.bounds)
        catcher.backgroundColor = .clear
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(actionBubbleCatcherTapped)))
        host.addSubview(catcher)
        host.addSubview(bubble)

        trashActionBubble = bubble
        trashActionPanel = panel
        trashActionCatcher = catcher
        trashActionSource = source

        // V226 (#1): V89-Reihenfolge — Layout bei Identity-Transform, DANN
        // Zeiger-Anker pinnen, DANN Intro-Scale (NaN-anchorPoint-Crashfamilie).
        layoutActionBubble(from: source, animated: false)
        bubble.pinAnimationToPointer()
        bubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        bubble.alpha = 0
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            bubble.alpha = 1
            bubble.transform = .identity
        }
    }

    /// Zeiger-Logik exakt aus `layoutPenPanel` (.top/.bottom-Zweig): Blase bevorzugt
    /// ÜBER der Karte (pointer .bottom), sonst darunter; X mittig über dem Anker.
    private func layoutActionBubble(animated: Bool) {
        guard let source = trashActionSource else { return }
        layoutActionBubble(from: source, animated: animated)
    }

    private func layoutActionBubble(from source: UIView, animated: Bool) {
        guard let bubble = trashActionBubble, let panel = trashActionPanel else { return }
        // V231 (#1): Geometrie im Host (Fenster) statt in dieser View — die
        // Blase darf bis an den Fensterrand statt an den Panel-Rand.
        let hostBounds = trashActionHost?.bounds ?? bounds
        let hostSafe = trashActionHost?.safeAreaInsets ?? safeAreaInsets
        // V226 (#1): Ohne gültige, finite Bounds niemals anpinnen/layouen —
        // NaN-Bounds führen in der Anchor-Logik zum CALayerInvalidGeometry-Crash.
        guard hostBounds.width > 40, hostBounds.height > 40,
              hostBounds.width.isFinite, hostBounds.height.isFinite,
              source.bounds.width > 0 else { return }
        let anchor = source.convert(source.bounds, to: trashActionHost ?? self)
        let width = min(panel.panelPreferredSize.width + 8, hostBounds.width - 24)
        let desiredHeight = panel.panelPreferredSize.height + 12 + 4
        let minY = max(12, hostSafe.top + 5)
        let bottomLimit = hostBounds.height - hostSafe.bottom - 12
        let spaceBelow = max(0, bottomLimit - (anchor.maxY + 9))
        let spaceAbove = max(0, (anchor.minY - 9) - minY)
        let below: Bool
        if spaceAbove >= desiredHeight {
            below = false
        } else if spaceBelow >= desiredHeight {
            below = true
        } else {
            below = spaceBelow > spaceAbove
        }
        let available = max(120, below ? spaceBelow : spaceAbove)
        let height = min(desiredHeight, available)
        let maxY = max(minY, bottomLimit - height)
        let x = min(hostBounds.width - width - 12, max(12, anchor.midX - width / 2))
        let y = min(maxY, max(minY, below ? anchor.maxY + 9 : anchor.minY - height - 9))
        let target = CGRect(x: x, y: y, width: width, height: height)
        bubble.pointerEdge = below ? .top : .bottom
        bubble.pointerX = anchor.midX - target.minX
        bubble.pointerY = anchor.midY - target.minY
        let bodyHeight = max(1, height - 12)
        let padX: CGFloat = 4
        let panelWidth = max(1, width - 2 * padX)
        let panelHeight = panel.panelPreferredSize.height
        let panelFrame = CGRect(x: padX, y: 0, width: panelWidth, height: panelHeight)
        let contentNeededH = panelHeight + 4
        let allowScroll = contentNeededH > bodyHeight + 1
        let targetContentSize = CGSize(width: width,
                                       height: allowScroll ? contentNeededH : bodyHeight)
        let apply = {
            bubble.setAnchorSafeFrame(target)
            bubble.contentView.contentSize = targetContentSize
            bubble.contentView.isScrollEnabled = allowScroll
            bubble.contentView.alwaysBounceVertical = allowScroll
            if !allowScroll && bubble.contentView.contentOffset.y != 0 {
                bubble.contentView.contentOffset = .zero
            }
            panel.frame = panelFrame
            bubble.layoutIfNeeded()
            panel.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0.0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    @objc private func actionBubbleCatcherTapped() {
        closeActionBubble(animated: true)
    }

    private func closeActionBubble(animated: Bool) {
        let bubble = trashActionBubble
        let panel = trashActionPanel
        trashActionBubble = nil
        trashActionPanel = nil
        trashActionHost = nil
        trashActionCatcher?.removeFromSuperview()
        trashActionCatcher = nil
        guard let bubble else { return }
        let finish = {
            bubble.removeFromSuperview()
            panel?.removeFromSuperview()
        }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseIn]) {
                bubble.alpha = 0
                bubble.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            } completion: { _ in
                finish()
            }
        } else {
            finish()
        }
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

    /// V224 (#1): „Der Eintrag soll smooth rausfahren" — die betroffenen Karten
    /// fahren weich aus (Fade + Rückwärts-Scale), die verbleibenden rutschen danach
    /// in ihre neuen Positionen (kein hartes Neuspringen).
    private func reloadItemsSmoothly(removedIDs: Set<UUID>) {
        var oldFrames: [UUID: CGRect] = [:]
        for (id, card) in itemCards where !removedIDs.contains(id) {
            oldFrames[id] = card.frame
        }
        reloadItems()
        setNeedsLayout()
        layoutIfNeeded()
        for (id, card) in itemCards {
            if let old = oldFrames[id] {
                card.transform = CGAffineTransform(
                    translationX: old.origin.x - card.frame.origin.x,
                    y: old.origin.y - card.frame.origin.y)
            }
        }
        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0.5,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            for (_, card) in self.itemCards { card.transform = .identity }
        }
    }

    private func animateRemovedCardsOut(_ ids: [UUID], completion: @escaping () -> Void) {
        let cards = ids.compactMap { itemCards[$0] }
        guard !cards.isEmpty else { completion(); return }
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
            for card in cards {
                card.alpha = 0
                card.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            }
        } completion: { _ in completion() }
    }

    private func restoreEntries(_ ids: [UUID]) {
        // V220 (#9): Lade-Overlay + ein Eintrag pro Runloop-Tick (Chunking).
        // V224 (#1): erst fahren die Karten aus, dann läuft die eigentliche Arbeit.
        animateRemovedCardsOut(ids) {
            self.beginTrashLoading("Wird wiederhergestellt…")
            self.runRestoreSteps(ids)
        }
    }

    private func runRestoreSteps(_ ids: [UUID]) {
        var remaining = ids
        func step() {
            guard let id = remaining.first else {
                reloadItemsSmoothly(removedIDs: Set(ids))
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
        // V224 (#1): Karten fahren wie beim Wiederherstellen zuerst weich aus.
        animateRemovedCardsOut(ids) {
            self.beginTrashLoading("Wird gelöscht…")
            self.runPurgeSteps(pageIDs: pageIDs, docIDs: docIDs, ids: ids)
        }
    }

    private func runPurgeSteps(pageIDs: [UUID], docIDs: [UUID], ids: [UUID]) {
        if !pageIDs.isEmpty { PageTrashStore.shared.purge(ids: pageIDs) }
        var remaining = docIDs
        func step() {
            guard let id = remaining.first else {
                reloadItemsSmoothly(removedIDs: Set(ids))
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
        // V227 (#2): Gemischte Auswahl (Seite + Notizbuch) bewegt beides nacheinander
        // (Notizbücher über den Ordner-Wähler, Seiten über den Dokument-Wähler) —
        // statt stillschweigend nur die Seiten zu bewegen.
        let allNotebookIDs = ids.filter { entryIsNotebook[$0] == true }
        let pageIDs = ids.filter { entryIsNotebook[$0] != true }
        if !allNotebookIDs.isEmpty, !pageIDs.isEmpty {
            // Zuerst die Seiten bewegen (Dokument-Wähler), danach die Notizbücher.
            presentMoveModalPagesOnly(ids: pageIDs) { [weak self] moved in
                guard let self, moved else { return }
                self.presentMoveModalNotebooksOnly(ids: allNotebookIDs)
            }
            return
        }
        let notebookIDs = allNotebookIDs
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
        presentMoveModalPagesOnly(ids: ids) { _ in }
    }

    /// V227 (#2): reine Seiten-Bewegung (Dokument-Wähler) — auch als erster Schritt
    /// der gemischten Auswahl. `onFinished(moved)` (false bei Abbruch).
    private func presentMoveModalPagesOnly(ids: [UUID], onFinished: @escaping (Bool) -> Void) {
        guard let firstID = ids.filter({ entryIsNotebook[$0] != true }).first,
              let item = PageTrashStore.shared.item(id: firstID) else {
            onFinished(false)
            return
        }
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
                        onFinished(true)
                        return
                    }
                    remaining.removeFirst()
                    // `move` ist @MainActor (ruft ensureDocumentPageExists) — dieser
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
            onFinished(false)
        }
        modal.presentAnimated()
    }

    /// V227 (#2): reine Notizbuch-Bewegung (Ordner-Wähler) — zweiter Schritt der
    /// gemischten Auswahl.
    private func presentMoveModalNotebooksOnly(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let modal = HomeMoveModalOverlay(mode: .libraryItems(
            folderIDs: [], documentIDs: Set(ids)))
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
                self.beginTrashLoading("Wird bewegt…")
                var remaining = ids
                func step() {
                    guard let id = remaining.first else {
                        DocumentLibraryStore.shared.moveDocuments(Set(ids),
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
    }

    private func confirmPurge(ids: [UUID]) {
        // V216 (G4): echtes App-Warnfenster (HomeMenuStyleAlert) statt System-Alert.
        // V224 (#1): „Lösch-Bestätigung = Apple-UIAlert (nicht eigener Dialog)".
        let alert = UIAlertController(
            title: ids.count == 1 ? "Endgültig löschen?" : "\(ids.count) Einträge endgültig löschen?",
            message: "Diese Aktion kann nicht rückgängig gemacht werden.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Endgültig löschen", style: .destructive) { [weak self] _ in
            self?.purgeEntries(ids)
        })
        if let vc = hostViewController() {
            vc.present(alert, animated: true)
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
        // V225 (#1a): „die Knöpfe … beim grünen Haken sind noch zu weit nach rechts.
        // Richte sie ein Stück weiter nach links aus" — der Abstand zum Select-Knopf
        // (im Auswahlmodus der grüne Kreis) wächst von 8 auf 26 pt, der Streifen endet
        // damit deutlich weiter links.
        let optW = max(60, (panelW - 16 - selectW - 26) - optX)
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
        let pad: CGFloat = 24
        let spacing: CGFloat = 20
        let availW = panelW - pad * 2
        let cols = 3
        let cellW = floor((availW - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        // V224 (#1): „mach sie etwas kleiner" — kompaktere Zellen, Titel größer.
        let cellH = floor(cellW * 1.04)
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

        // V231 (#1): Blase im Fenster-Host bei Layout-Änderungen (Rotation/
        // Fenstergröße) neu zur Karte ausrichten.
        if trashActionBubble != nil {
            layoutActionBubble(animated: false)
        }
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
        previewImage.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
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
        // V224 (#1): „kein grauer Rand, sondern grauer Schatten" — Haarlinien-Rand
        // weg, dafür ein weicher grauer Schatten unter der Vorschau-Karte.
        previewBox.layer.borderWidth = 0
        previewBox.layer.borderColor = UIColor.clear.cgColor
        previewBox.layer.shadowColor = UIColor.black.cgColor
        previewBox.layer.shadowOpacity = 0.16
        previewBox.layer.shadowRadius = 9
        previewBox.layer.shadowOffset = CGSize(width: 0, height: 5)
        previewBox.clipsToBounds = false
        previewBox.isUserInteractionEnabled = false
        addSubview(previewBox)
        previewImage.contentMode = .scaleAspectFill
        previewImage.clipsToBounds = true
        previewImage.layer.cornerRadius = 10
        previewImage.layer.cornerCurve = .continuous
        previewBox.addSubview(previewImage)
        // V224 (#1): „Titel größer".
        nameLabel.font = AppTheme.futuraMedium(13.5)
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
        // V224 (#1): „der grüne Auswahl-Hintergrund muss persistent bleiben" —
        // ROOT CAUSE V223: `isHighlighted`-didSet hat das Overlay beim Loslassen
        // auf 0 animiert und löschte damit die grüne Auswahl. Zustand wird jetzt
        // gemerkt; Hover/Druck hebt nur noch zusätzlich.
        selectionShown = visible
        selectionStateOn = selected
        highlightOverlay.backgroundColor = selected
            ? AppTheme.penSelection.withAlphaComponent(0.24)
            : UIColor.systemGray.withAlphaComponent(0.22)
        highlightOverlay.alpha = (selected || isHighlighted) ? 1 : 0
    }

    @objc private func tapped() {
        onTap?()
    }

    /// V224 (#1): gemerkter Auswahl-Zustand (grüner Hintergrund bleibt persistent).
    private var selectionShown = false
    private var selectionStateOn = false

    override var isHighlighted: Bool {
        didSet {
            // V218 (#13): grau-transparenter Hover/Klick-Background OHNE Schatten,
            // im Normalzustand unsichtbar. V224 (#1): die grüne AUSWAHL bleibt.
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.highlightOverlay.alpha = (self.isHighlighted || self.selectionStateOn) ? 1 : 0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightOverlay.frame = bounds
        // A5-Porträt-Verhältnis (0,72) — Vorschau mittig über dem Namen.
        // V223 (#3): „alles größer" — die Box füllt die größere Zelle, Name darunter.
        let boxH = min(bounds.height - 42, floor((bounds.width - 16) / 0.72))
        let boxW = floor(boxH * 0.72)
        previewBox.frame = CGRect(x: floor((bounds.width - boxW) * 0.5), y: 8,
                                  width: boxW, height: boxH)
        previewImage.frame = previewBox.bounds
        // V223 (#3): „Ankreuz-Haken mittig unten in der Vorschau" — der Badge-Frame
        // wird NACH `previewBox.frame` gesetzt. V224 (#1): „Ankreuz-Punkte größer und
        // ein Stück weiter nach oben" — 28 pt, höher gesetzt.
        checkCircle.frame = CGRect(x: previewBox.frame.midX - 14,
                                   y: previewBox.frame.maxY - 42,
                                   width: 28, height: 28)
        let nameY = 8 + boxH + 8
        nameLabel.frame = CGRect(x: 4, y: nameY, width: bounds.width - 8, height: 22)
    }
}

// MARK: - Aktions-Sprechblase (BubbleHostedPanel im SidebarPageMenu-Stil)

/// V225 (#1b): „Was möchtest du tun?"-Menü als ECHTE Sprechblase — 1:1 der Stil von
/// `SidebarPageMenuPopoverViewController`: 286 pt breit, gruppierte
/// `RoundedActionButton`-Zeilen (46 pt, Icon + Label, `AppTheme.futuraDemi`,
/// Gruppen-Ecken per maskedCorners, Haarlinien-Trenner `AppTheme.border`,
/// 10 pt Gruppenlücken, pad 14, y0 = 12), destruktiv in systemRed.
/// Präsentiert in `AccessoryBubble` mit Zeiger zur Karte (siehe `showActionPopup`).
final class TrashActionBubblePanel: UIView, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onRestore: (() -> Void)?
    var onMove: (() -> Void)?
    var onPurge: (() -> Void)?
    /// V226 (#1): Ersatz für `UIViewController.preferredContentSize` — das Panel
    /// ist jetzt ein REINES UIView. Das VC-Containment (`addChild`/`didMove`/
    /// `removeFromParent`) war neu in V225 und hat beim Tippen auf Einträge die
    /// App zum Absturz gebracht; die bewährten Blasen (`showPenPanel`-Familie,
    /// `MoreTemplatesOverlayView`) arbeiten mit reinen Views bzw. ganz ohne
    /// Kind-View-Controller.
    var panelPreferredSize = CGSize(width: 286, height: 82)

    private let showsMove: Bool
    private let scrollView = BubbleScrollView()
    private var rowButtons: [RoundedActionButton] = []
    private var rowActions: [() -> Void] = []
    private var dividers: [UIView] = []
    private var groupRanges: [Range<Int>] = []

    init(ids: [UUID], showsMove: Bool) {
        self.showsMove = showsMove
        super.init(frame: .zero)
        let rowH: CGFloat = 46
        let rows = showsMove ? 3 : 2
        let divs = showsMove ? 1 : 0
        // Zeilen (46) + Haarlinien (1) + Gruppenlücke (10) + Rand oben/unten (24).
        let idealH = rowH * CGFloat(rows) + CGFloat(divs) + 10 + 24
        panelPreferredSize = CGSize(width: 286, height: idealH)
        backgroundColor = .clear

        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        addSubview(scrollView)

        buildRows()
    }

    required init?(coder: NSCoder) { fatalError("Use init(ids:showsMove:)") }

    private func makeRowIcon(assetName: String, fallbackSymbol: String) -> UIImage? {
        if let raw = BlattwerkArtwork.fixed(assetName, traits: UITraitCollection.current) {
            return UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 14.4, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    private func buildRows() {
        struct RowSpec {
            let title: String
            let icon: UIImage?
            let destructive: Bool
            let action: () -> Void
        }

        let groups: [[RowSpec]] = [
            {
                // V231 (#1): Wiederherstellen-Pfeil je nach Modus (weiß im Dark Mode).
                let arrowAsset = UITraitCollection.current.userInterfaceStyle == .dark
                    ? "B03ArrowLeftWhite" : "B03ArrowLeftBlack"
                var g = [RowSpec(title: "Wiederherstellen",
                                 icon: makeRowIcon(assetName: arrowAsset,
                                                   fallbackSymbol: "arrow.uturn.backward"),
                                 destructive: false,
                                 action: { [weak self] in self?.onRestore?() })]
                if showsMove {
                    g.append(RowSpec(title: "Bewegen",
                                     icon: makeRowIcon(assetName: "B04MoveBookGreen",
                                                       fallbackSymbol: "folder"),
                                     destructive: false,
                                     action: { [weak self] in self?.onMove?() }))
                }
                return g
            }(),
            [RowSpec(title: "Endgültig löschen",
                     icon: makeRowIcon(assetName: "G08DeleteRed", fallbackSymbol: "trash"),
                     destructive: true,
                     action: { [weak self] in self?.onPurge?() })]
        ]

        for group in groups {
            let startIdx = rowButtons.count
            for (i, item) in group.enumerated() {
                let btn = RoundedActionButton(frame: .zero)
                btn.usesFullPillCorners = false
                btn.customCornerRadius = 22
                btn.layer.cornerCurve = .continuous
                btn.setLabel(item.title, destructive: item.destructive)
                btn.setLeadingIcon(item.icon)
                if group.count == 1 {
                    btn.layer.maskedCorners = [
                        .layerMinXMinYCorner, .layerMaxXMinYCorner,
                        .layerMinXMaxYCorner, .layerMaxXMaxYCorner
                    ]
                } else if i == 0 {
                    btn.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                } else if i + 1 == group.count {
                    btn.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                } else {
                    btn.layer.maskedCorners = []
                }
                btn.tag = 100 + rowButtons.count
                btn.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
                scrollView.addSubview(btn)
                rowButtons.append(btn)
                rowActions.append(item.action)

                if i + 1 < group.count {
                    let div = UIView()
                    div.backgroundColor = AppTheme.border
                    div.isUserInteractionEnabled = false
                    scrollView.addSubview(div)
                    dividers.append(div)
                }
            }
            groupRanges.append(startIdx..<rowButtons.count)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }

        scrollView.frame = bounds
        let pad: CGFloat = 14
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 46
        var y: CGFloat = 12
        var divIdx = 0

        for (gIdx, range) in groupRanges.enumerated() {
            for idx in range {
                rowButtons[idx].setRestingFrame(CGRect(x: pad, y: y, width: listW, height: rowH))
                y += rowH
                if idx + 1 < range.upperBound && divIdx < dividers.count {
                    dividers[divIdx].frame = CGRect(x: pad, y: y - 0.5, width: listW, height: 1)
                    divIdx += 1
                }
            }
            if gIdx + 1 < groupRanges.count {
                y += 10
            }
        }
        let totalH = y + 12
        scrollView.contentSize = CGSize(width: w, height: totalH)
        scrollView.isScrollEnabled = totalH > h + 1
    }

    @objc private func rowTapped(_ sender: RoundedActionButton) {
        let idx = sender.tag - 100
        let action: () -> Void = rowActions.indices.contains(idx) ? rowActions[idx] : {}
        // V226 (#1): Schließen über den Callback (kein `PopoverChrome.dismiss(self)` —
        // das Panel ist kein UIViewController mehr).
        onBubbleDismiss?()
        action()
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
