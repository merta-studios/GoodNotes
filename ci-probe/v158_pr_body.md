# V158

Vier Nutzerprobleme an der Ursache gefasst, plus die eigentliche Ursache des V154–V156-„Fenster wird nie sichtbar“-Fehlers.

## P2 — Zoom-Übersicht

- **Streifen bleibt frisch gelayoutet:** `layoutSubviews` ruft `layoutBluePreview()` jetzt bedingungslos auf (das alte `isBluePreviewVisible`-Gate ließ den grünen Auto-Advance-Streifen nach Rotation/Resize auf einem veralteten Frame).
- **Rücksprunglinien überleben das Schließen:** `dismissZoomAutoAdvancePreview` löscht die gecachte Streifen-Doc-Rechteck nicht mehr — `setBluePreview(false)` löscht nur den Pfad, `syncZoomOverviewOverlay` speist die zwei SOLIDEN Linien aus dem Cache immer wieder ein, sobald `stripDoc.width > 0.0001`.
- **Zwei-Zeilen-Box wirklich zwei Zeilen:** Iso-/Hex-/Musik-Vorlagen melden ihre echten Linienabstände (7,0 / 7,8 / 20,0 mm), Leer-/Importierte fallen auf die eigene Schreibzeilenhöhe der App zurück statt blind 10 mm, und die abgeleitete Box behält Breite+Höhe durch den neuen Positions-Clamp `clampTwoLineBoxPosition` — die harte `minBoxWidthNorm`-Untergrenze bläht sie nicht mehr auf („zu riesig … keine zwei sondern vier“).
- **„Nur so weit scrollen wie nötig“:** die Korrektur misst den Live-Präsentationsframe (`visibleDocumentScreenFrame`), der Gleitflug startet vom presentationsbewussten Rechteck, und jeder fließende Motion-Zustand (Koordinator-Animation, Native-Release-Motion, Inset-Settle) blockiert mit einem Retry nach 0,35 s statt gegen ein Flug-Ziel zu korrigieren („Sprung“).
- **Synchroner Slice-Backfill:** `bakeZoomPageNow(forPage:)` backt den committed Zoom-Slice direkt für jede Seite, die die Zoom-Rechteckung schneidet (`zoomIntersectingPageIdxs`), statt auf die asynchrone Pipeline zu warten.

## P5 — Seitenfokus beim Scrollen (Flackern)

Die V155-Ergänzung `refreshIncomingPageInkAfterFocusSwitch` präsentierte ein **zweites Metal-Drawable**, während der Finger den Scrollview noch fuhr — exakt das gemeldete „neue Seite flackert“ Mittelscroll. Der Seitenwechsel selbst ist bereits atomar (eine CATransaction); während der Finger-Navigation wird jetzt nur die Scene-Daten neu committet, die affine Komposition hält das Drawable am Papier und `finishMetalCompositingNavigation` rendert einmal beim Landen neu. Der One-Shot-Async-Safety-Retry ist entfernt.

## P7 — Buntstift-Doppelschicht

- **`appendedZoom`-Doppelschicht:** übernimmt die Zoom-Projektion den Strich sofort, wird die Handoff-Kopie nicht mehr obendrauf gehängt — vorher zeichnete derselbe halbtransparente Strich 0,30 s lang doppelt („zwei Buntstift-Schichten übereinander“).
- **`pkLiveCrayonSurface`:** die Nicht-Metal-Live-Fläche rendert nur noch, wenn die Metal-Live-Fläche tatsächlich fehlt.
- **Tessellator:** `CrayonSample`/`sampleAt`/`support` ersetzen den einzelnen `rgba8`; Einzelpunkt-Fächer werden nicht mehr verworfen (Stütz-Scheiben pro Winkel), Ribbon behält seinen Stütz-Rand, Caps ihren halben Oval-Rand, alle Ränder/Quads blenden per `alpha8` je Sample aus — ein durchgehender Layer vom ersten bis letzten Sample. Keine Shader-Änderungen.

## P6 — Vorlagen-Fenster: Größe / Ausrichtung / Dicke

Sie fahren jetzt den **echten klassischen Host** an: der neue `TemplateSettingsPanelController` (`UIViewController & BubbleHostedPanel`) wird über `showOverlaySettingsPanel` → `showPenPanel` in die gemeinsame Stift-Blase gehängt — exakt wie Haupt Stift / Lasso / „mal ansehen und kopieren“: gleiche Liquid-Glass-Chrome, Titel + „Schließen“-Button, Pointer-Verankerung, Bottom-Sheet-Einflug bei kleinen App-Größen, die eine wahre Ein-/Aus-Klapp-Animation. Die V157 Overlay-Pfeil-Blase ist gelöscht.

**Die eigentliche Ursache des V154–V156-„nie sichtbar“-Fehlers ist gefasst:** der Geometry-Pass barg die gemeinsame `penBubble` bei jedem Layout unter das modale Overlay (`bringSubviewToFront(overlay)`). Er frontet die Blase jetzt unmittelbar nach dem Overlay wieder auf — die V154-HitTest-Freistellung deckt die Touch-Routing bereits ab. Ein Tap anderswo in der Overlay-Karte schließt das Fenster (klassische Close-Animation, 0,35-s-Torschutz gegen den eigenen Öffnungs-Tap), die Zeilen-Toggles bleiben erhalten, und der host-gesteuerte `dismissAllOpenPopovers` synchronisiert den Toggle-Zustand über `hostedSettingsPanelClosedExternally()`.

## Version & Checks

- `VERSION` 158, Projekt umbenannt nach `GoodNotesBetaV158.swiftpm` (`Package.swift`, `@main`-App-Typ), README/VERSIONS synchron.
- `python3 scripts/check_version.py` ✅ · `python3 scripts/check_geometry.py` ✅ · `git diff --check` ✅ · neues `scripts/check_v158.py` (V158-Verträge, alle Blöcke/Strings gegengeprüft) ✅
- **Kein Compiler und kein iPad-Laufzeittest in dieser Umgebung** — alle Änderungen sind statisch gegengeprüft (Symbol-Definitionen, Klammern-Balance je Datei, Aufrufer-Grep). Ehrlich ausstehend: der iPad-/Pencil-Laufzeittest durch den Nutzer.
- Bewusst **nicht** umgesetzt: die inkOnly-Zoom-Slice-Bake-Umstellung (offener Theory-Punkt, keine Eile); die optionalen Druck-Boden-Werte (0,22/0,40/0,18/0,16/0,46) bleiben, bis der Nutzer die aktuelle Buntstift-Wirkung bewertet.
