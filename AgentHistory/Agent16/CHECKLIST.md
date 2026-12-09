# Agent 16 — Ehrliche Arbeitsliste (Runde ab V200)

**Quelle:** Die *finale Beobachtung des Nutzers zu V200* aus `AgentHistory/Agent15./Chat`
(Emojis ✅ ⚠️ ❌ ⏰ 📌 📈 wörtlich übernommen) **plus** der neue Zoom-Punkt vom 09.12.
**Nicht** die alte `CHECKLIST_V197+.mdSTIMMT NICHT` — die war Agent 15s Eigenbewertung und
stimmt nach Geräteetest des Nutzers größtenteils nicht.

Legende: ✅ funktioniert · ✅⚠️ funktioniert, aber … · ⚠️ teilweise/falsch · ❌ kaputt/fehlt · ⏰ noch nicht am Gerät getestet · 📌 neu (Nutzer)
Bewegungsspalte: ⬜ offen · 🔍 Beweis im Code gefunden · 🔧 in Arbeit · ✅ Code umgesetzt, Gerätetest steht aus · ✅✅ am Gerät bestätigt

| # | Bereich | Punkt (Nutzer-Wortlaut gekürzt) | Befund am V200 | Beweis / Fundstelle | Status |
|---|---------|----------------------------------|----------------|----------------------|--------|
| 1 | 📌 Regression | **Bar 3 wird nicht mehr hinter Bar 2 geclippt** | 😡 neu durch Agent 15 | `restoreBar3AfterTopBarsReveal()` (V200 #15) reißt per `removeAllAnimations()` die Animation raus und springt sofort auf die Endposition, während Bar 2 noch einfährt → Bar 3 nie hinter Bar 2. Beim Ausblenden blitzt Bar 3 zusätzlich sofort weg (`layoutSubviews` setzt `isHidden = true` mitten in der Animation) statt hinter Bar 2 hochzurutschen. **Fix in V201:** Prep vor der Animation (`prepareBar3ForTopBarsReveal`, Start auf `offscreenCenter`), grüne Bars während des Slides opak, `isHidden`/Alpha erst im Hide-Completion, erzwungene Geschwisterreihenfolge in `setFloatingHidden`. | ✅ Code umgesetzt (V201), Gerätetest steht aus |
| 2 | 📌 Regression | 😡 „durch deine Arbeit wahrscheinlich noch mehr Fehler eingebaut" | offene Regressionssuche | Systematischer Diff V196→V200 (PR #292…#303) Datei für Datei | 🔍 |
| 3 | Stift/ohne Pencil | Ohne Apple Pencil: Erkennung zoomen/verschieben/schreiben schlechter, nach dem Loslassen verschwindet die Linie, Zoomen schwer | ❌ „Noch schlechter gemacht" | V189/#1 Stift-Erkennung (`stylusInputMode`, Bewegungskriterium) erneut prüfen | ⬜ |
| 4 | Formen | Zeichnen-und-Halten: Füllung **nur** bei exakt eingerasteter geschlossener Form — „IMMER NOCH NICHT GEGIXT" | ❌ „Noch schlimmer" | `InkStroke.isSnappedClosedForm` + alle vier Füll-Pfade + Export-Gate erneut prüfen | ⬜ |
| 5 | Home | Ordner-erstellen-Fenster: Regenbogen-Button blasser + grauer Rand (gleiche Größe wie andere), Ordner-Icon größer | ⚠️ „Das meiste nicht erfüllt" | `HomeCreateNotebookModalOverlay` | ⬜ |
| 6 | Home | Neues Fenster: Einsetzen-Button „total verrutscht" | ⚠️ | `HomeScreenView` Zwischenablage-Bereich | ⬜ |
| 7 | Bar 1 | Tabs dynamische Länge (min. aktuelle Größe, max. halber Bildschirm, nur aktiver Tab Pfeil) | ✅⚠️ „zu schnell animiert" | Tab-Layout-Animation (`bar1TabsScrollView`) | ⬜ |
| 8 | Text | Format/Farbe ohne Markierung wirkt auf ganzen Text | ✅ „Vollständig wie gewünscht" | — (V197 #6) | ✅ |
| 9 | Text | Einheitliches System beim Text schreiben: einmal wegklicken → solange keine Buttons außer der Text-Leiste, Tastatur aus | ❌ „nicht gemacht" | Text-Edit-Modus/Focus-Handling | ⬜ |
| 10 | Aktionen | Abdunkeln + Apple-Spinner bei komplexen Aktionen (Seiten drehen, große PDF-Importe, lange Vorgänge) | ❌ „nicht gemacht" | V199 #8 (Overlay) war nur teilweise/kaputt — neu aufsetzen | ⬜ |
| 11 | Seitenleiste | Bei ausgewählten Seiten: Drehen + Löschen raus, „Mehr" (Symbol wie Bar 2 rechts) mit Papierkorb + Drehen darin | ⚠️ „Mehr zeigt keine Auswahl an" | `PagesSidebarView` Aktionsleiste | ⬜ |
| 12 | Home | Sterne weiter oben rechts; Sortieren funktioniert; linke Ecken eckig; keine Trennlinie rechts; quadratischer Hover-/Klick-Hintergrund überall; Klick abdunkeln; Stern weiß bei dunklen Ordnern; Buttons größer/dunkler/bessere Animationen; Auswahl-Kreis wie Vorlagen-Verwaltung; „Alle auswählen/abwählen" ohne Icon; überall „Keine Inhalte."; Ordner-Gleit-Animation langsamer; Pfad nur überblenden | ❌⚠️ „Auswählen und das meiste nicht eingebaut" | `HomeScreenView`, `HomeFolderSystem` | ⬜ |
| 13 | Import | PDFs/Bilder mit perfekter maximaler Qualität importieren | ❌ „Nicht eingebaut" | V198 #11 deckte nur Pfade ab — Nutzer-Formulierung „perfekt maximal" prüfen | ⬜ |
| 14 | Einstellungen | „Vorlagen verwalten" mit Untermenü Papier/Umschlag (beides erreichbar); Hilfe → „Alle Dokumente löschen"; Papierkorb in Hauptseite unter „Anderes" | ❌ „Zu Umschlag vorlagen bearbeiten kommt man nicht. Zu Papierkorb kommt man nicht." | `TemplateSettingsWindows`, `TrashOverlayView`, Einstellungs-Root | ⬜ |
| 15 | Bar 3 | Obere Leiste aus-/einblenden: Bar-3-Zustand merken **und** Animation mitfahren | ✅⚠️ „Ja, aber animiert sich nicht mit. Fixen!" | identisch mit #1 (ein Fix) | ✅ Code umgesetzt (V201), Gerätetest steht aus |
| 16 | Speicher | Letzte Seite bei geschlossenen Tabs manchmal nicht gespeichert; Seite verrutscht nach unten | ⏰ „Wird später getestet" | — (Speicher-System laut Nutzer sonst OK — **nicht** angehen ohne neuen Befund) | ⏰ |
| 17 | Fenster | „In neuem Fenster öffnen": richtiger Inhalt (z. B. die Seite), nicht im Fullscreen | ⚠️ „Öffnet nicht wirklich das was man wollte" | `AppWindowOpener` (V200 #17) | ⬜ |
| 18 | Scrollbar | Echte Apple-Scrollbar rechts (zoom-adaptiv, ziehbar), nur Seitenhöhen cachen, Lazy-Load der Seiten | ❌ „Ist keine Apple scroll bar, kommt nicht zuverlässig" | `PageScrollIndicator` (V199/V200 #18) — prüfen ob `UIScrollView`-Indicator statt Eigenbau | ⬜ |
| 19 | Timer | Fenster: „Zeit ab jetzt"/„Bis zu einer Uhrzeit" mit zwei Rädern, Umrechnung, min. 5 Min., Standard nicht persistiert; während Lauf nur die zwei Schalter bedienbar, Rest transparent (nicht „Bar transparent" — Fenster nicht kaputt, nicht „hoch 10") | ⚠️ „komplett verbuggt, hässlich hoch 10, Schalter nicht änderbar, Bar transparent" | `TimerFeature` (V200 #19) komplett nachkonstruieren | ⬜ |
| 20 | Textfeld | Zwischenablage in Textfeldern: Einfügen-Icon, Einfügen am Cursor, Kopieren des Textfelds, Long-Press „Einsetzen", auch Bilder | ⏰ „Noch nicht getestet" | V200 #20 — am Gerät prüfen | ⏰ |
| 21 | Zwischenablage | App-Zwischenablage = System-Zwischenablage (Ordner kopieren, woanders Text, zurück → Ordner einfügen) | ⏰ „Noch nicht getestet" | `SystemClipboard` (V197 #21) — am Gerät prüfen | ⏰ |
| 22 | Bewegen | Bewegen-Fenster: Öffnen/Schließ-Animation wie andere Fenster, normale Größe (wie Einstellungen), nichts gedimmt (nur grauer Klick-Effekt), keine „eigener Ordner"-Markierung, bewegtes Objekt nicht doppelt unten, Pfad aufgeklappt + zentriert, bessere Expand-Animation (Pfeil dreht, Höhe wächst), Blattwerk-Pfeil, Seitenleiste: Seite direkt bewegbar | ❌ „komplett kaputt gemacht …10 mal weniger Positives als Negatives" | `HomeMoveModalOverlay` neu aufsetzen | ⬜ |
| 23 | Bar 1 | Pfeil-nach-unten + Kreuz aus Blattwerk-Icons | ❌ „Nicht eingebaut" | `BlattwerkArtwork` / Bar-1-Buttons | ⬜ |
| 24 | Export | Icon grau wenn Typ nicht gewählt; Dateiname leer mit grauem Platzhalter; Fenster scrollt bei Tastatur mit; GoodNotes-Icon `IMG_9667`, Advanced-Icon `634FB38A` | ❌ „das einzigste ist der Platzhalter" | Export-Fenster | ⬜ |
| 25 | App-Icon | Neues App-Logo = `634FB38A…` **grün** (nicht das blaue) | ❌ „das ist das blaue, es sollte das grüne sein" | `AppLogo.imageset` | ⬜ |
| 26 | Export | `.goodnotesadvanced`: eigenes Format, Share-Sheet, nur Seiten importierbar, Notizbücher nur speichern, Seite-hinzufügen kann importieren — **und der Export darf die App nicht aufhängen** | ❌ „Export hängt die komplette App auf dass man sie neustarten muss" | `GoodNotesAdvancedFile` + `ZipArchiveWriter` — **Hang analysieren** (Hauptschuld!) | ⬜ |
| 27 | Notizbuch | Notizbuch-Auswahl/Cover: Name tiefer + dünn (wie Ordner), Cover-Auswahl exakt wie Papier-Vorlagen-Seite (grauer Hero oben links mit Schatten, „Papier"/„Leer"-Stil, Rechts), Klick/Hover grau, Umschlag-Seite wie Papier-Seite (Design, Animationen, alles) | ❌ „richtig richtig schlecht, nichts geändert" | `CoverTemplatesFeature`, Notizbuch-Auswahl | ⬜ |
| 28 | Menü | „Dokument anpassen" raus (Home + Bar 1), Titel in Textbox editierbar wie Ordner, **verbleibende Optionen passend verknüpft** | ❌ „Option raus, aber nicht verknüpft" | Dokument-Auswahlmenü | ⬜ |
| 29 | Umschläge | Neues Umschlag-System: Umschlag Pflicht beim Anlegen, 2 Startseiten, Umschlag = Seite 1 (zeichnen möglich), löschen/neu erstellen über Umschlag/Papier-Umschalter (Seite-hinzufügen + Vorlagen verwalten), beliebig viele Umschläge | ❌ „Schrott System, User ist wütend" | `CoverTemplatesFeature`/Seitenlogik — komplett überarbeiten | ⬜ |
| 30 | Umschläge | Standard-Umschlag-Vorlagen deutlich besser (nicht „destilliert, meist simple Hefter") | ❌ „nicht gemacht" | Cover-Vorlagen-Design | ⬜ |
| 31 | Zoom-Ansicht | Zeichnen-und-Halten in Zoom-Ansicht rastet beim Loslassen auf weit entfernte Linie ein | ❌ „nicht gemacht" | Zoom-View Shape-Snap | ⬜ |
| 32 | Formen | Dynamische Kurven/Eckkurven: Einrasten nicht zu früh, Toleranz abhängig von Strichdicke | ❌ „nicht eingebaut" | `DynamicCurveGeometry`/Snap-Logik | ⬜ |
| 33 | Lasso | Farbwähler in Lasso-Bar darf keinen Farb-Slot eines Stifts ändern | ✅ „Umgesetzt" | V200 #33 | ✅ |
| 34 | Stift-Vorschau | Erweiterte Strichvorschau-Einstellungen: Untermenü „Strichvorschau beim Hovern" (Titel korrekt, kein Text rechts, Design passend, haptisches Feedback, **keine Klammern**), Auftauchen-Zeiten (0,25 s / 0,5 s / 1 s / erst nach erneutem Hover — nicht „viel zu lang"), Sichtbarkeit 25/50/75/100 %, Werkzeugfilter (Schalter aus → Auswahl darunter einblendbar, Deckkraft wirkt) | ❌ ausführliche Fehlerliste des Nutzers | Eingabe-Stift-Menü komplett nach Vorgabe | ⬜ |
| 35 | Tape | „Gerade Linie": erst nach Loslassen bei ansatzweise gerader Linie, immer gleiche Drehung; Rotations-Tool ohne Strichvorschau → Standardrotation + Delta | ❌ „beim Ansetzen wird die Linie jetzt immer gerade statt gedreht" | Tape-Gerade-Logik | ⬜ |
| 36 | Auswahl | Drehen beim Verschieben: Stiftdrehung doppelt so groß (Faktor 0,5), erstes Einrasten unverändert | ✅⚠️ „eingebaut, aber Einrasten jetzt zu schwach" | Faktor-0,5-Pfad + Snap-Schwelle nachjustieren | ⬜ |
| 37 | Crash | Bar 2 → „Mehr" → „Gehe zu Seite" stürzt ab | ⏰ „Noch nicht getestet" | V200 #37 Guard — am Gerät prüfen | ⏰ |
| 38 | Fenster | Fenstergrößen-Änderung (Multitasking/Doppel-Tipp) zuverlässig erkennen: Seitenhintergrund darf nicht fehlen | ❌ „nicht behoben!" | V200 #38 Watchdog — Verhalten prüfen/verbessern | ⬜ |
| 39 | Lasso | Ausklappen/Einklappen-Icon (Notizzettel) exakt richtig groß (weder zu groß noch zu klein) | ❌ „an der einfachsten Sache gescheitert, jetzt zu klein" | Icon-Größe in Lasso-Bar | ⬜ |
| 40 | Formen | Draw-Shape/Zeichnen-und-Halten-Erkennung insgesamt **deutlich besser** (auch erstes Unter-Tool) | ❌ „1000× schlechter" | `ShapeRecognition` — Vorher/Nachher-Kriterien neu abstimmen | ⬜ |
| 41 | 📌 Zoom | **Unterschiedliche Seitengrößen dürfen keinen unterschiedlichen maximalen Zoom bestimmen — kein seitenabhängiger Maximal-Reinzoom** | 📌 neu (Nutzer 09.12.) | Beweis: `effectiveMaximumZoom` in `NotebookView.swift` berechnet `canvasRect.width / (pageSize.width * 0.30)` — hängt direkt an der aktiven Seitengröße (schmale Seite → höherer Max-Zoom, breite Seite → niedriger; bei gemischten Seitengrößen im Dokument ändert sich der Deckel beim Blättern und rastet den Zoom zurück). **Fix in V201:** `effectiveMaximumZoom` einheitlich `100`, ohne `pageSize`-Bezug. | ✅ Code umgesetzt (V201), Gerätetest steht aus |

## Arbeitsregeln (vom Nutzer bestätigt)

- **Nichts als „erledigt" markieren, ohne den Code gelesen/geändert zu haben.** CI-Grün ≠ Funktion.
- Jeder Punkt: zuerst **Beweis** (Fundstelle im Code oder Gerätebeobachtung), dann Fix, dann Checkliste.
- Speicher-System (Punkt 16) ist laut Nutzer **behoben und getestet** — nicht angehen.
- PR #304 (anderer Branch, V201) ist vom Nutzer geschlossen — ignorieren.
- Version +1 pro abgeschlossener Runde; `check_version.py` + `check_geometry.py` + `git diff --check`; PR → merge.
- In mehreren Durchgängen arbeiten; Qualität vor Tempo.
