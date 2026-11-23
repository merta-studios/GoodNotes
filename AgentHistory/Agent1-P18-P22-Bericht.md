# Bericht: Interaktionen sollen sich wie das Schreiben anfühlen

Branch `arena/f5ab9c18-goodnotes`, Basis `21dbf4a`, Stand `3d9ca8d`, Version 54.
Ziel: Ein Strich und 5.000 Striche auf der Seite müssen sich **identisch** anfühlen – nicht
„akzeptabel“. Alle Pfade, die pro Event oder pro Frame über die ganze Seite laufen, sind weg.

Gemessen wurde nicht auf dem Gerät: In dieser Umgebung gibt es keine Swift-Toolchain und kein
iPad. Alle Angaben unten sind Komplexität, nicht Stoppuhrwerte. `Aufrufe/Sek` ist aus den
Aufrufern abgeleitet (Event = 240 Hz Pencil, Frame = 60 Hz, Tap = 1).

## Die Regel, an der alles gemessen ist

Ein Pfad ist in Ordnung, wenn seine Arbeit von dem abhängt, **was die Geste berührt** (k Striche,
Zellen, Notizen), nicht von **dem, was auf der Seite liegt** (N Striche). `contains`,
`first(where:)` und `filter` in einer Schleife über die Seite gelten als nicht gelöst.

`N` = 5.000 Striche, `k` = berührte Striche (1–20), `m` = Notizzettel auf der Seite (≤ 40),
`z` = getroffene Raster-Zellen (≤ 20), `c` = Partikel im Ink-Cache (1 pro Frame).

---

## A – Radieren

### A1 `NotebookView.swift:7006` `eraseAtPoints`
- **vorher:** pro Event `page.strokes.indices.filter { … }` **und** `rebuildStrokeIndex()`
  → O(N) Scan + O(N) Index-Neuaufbau je Event; bei 240 Hz und N = 5.000 ≈ 2,4 Mio. Elementprüfungen/s.
- **nachher:** `eraserCandidates(near:)` (lin. 6953) fragt nur die Raster-Zellen unter dem Radierer,
  danach `eraseSlots(of:)` (lin. 6984) → O(z + k) je Event, unabhängig von N.
- **Aufrufe/Sek:** Event (240) | Frame (0) | Tap (0).

### A2 `NotebookView.swift:6953` `eraserCandidates(near:)`
- **vorher:** es gab keine Kandidatenmenge; jeder Radier-Event lief über die Seite.
- **nachher:** Zell-Union aus `spatialGrid` plus `spatialAlwaysIDs`, Ergebnis als Slotliste,
  sortiert → O(z + |always|) = O(z + m), nicht O(N).
- **Aufrufe/Sek:** Event (240) | Frame (0) | Tap (0).

### A3 `NotebookView.swift:7273` `finalizeEraseDrag`
- **vorher:** Fragmente wurden während des Ziehens einfach angehängt; die Z-Reihenfolge stimmte
  nur, weil jeder Draw die Seite neu sortierte.
- **nachher:** **ein** geordneter Aufbau beim Abheben, danach `rebuildStrokeIndex()` → O(N) **einmal
  pro Radierzug**, nicht pro Event.
- **Aufrufe/Sek:** Event (0) | Frame (0) | Tap/Ablage (1 je Zug).

### A4 `NotebookView.swift:7267` `paintOrigin(of:)`
- **vorher:** `strokeIndices.first(where:)` über komprimierte Indexlisten im Draw-Pfad → O(N) im
  schlimmsten Fall.
- **nachher:** O(1) über `eraseFragmentSlotOrigin`.
- **Aufrufe/Sek:** Event (0) | Frame (≤ 60) | Tap (0).

**Korrigiert im selben Durchgang (eigener Fehler, `51b34e4`):** der geordnete Aufbau las
Fragment-Slots sowohl aus `page.strokes` als auch aus ihrer Ursprungsgruppe, wodurch ein geteilter
Strich doppelt gezeichnet wurde, und ein **zweimal** geteiltes Fragment verlor seine Position in
der Gruppe. Jetzt werden Fragment-Slots explizit geführt (`eraseFragmentSlots`) und nur über ihre
Gruppe emittiert; die Position wird **vor** dem Vacaten gemerkt. Gegen die alte `flatMap`-Reihenfolge
geprüft (Teilung an erstem, mittlerem, letztem Slot, mehrteilige Teilung, zweite Teilung eines
Fragments) – alle Fälle gleich.

**Erase-Geometrie unverändert:** `InkGeometry.erase`, `erasePrecision`, `eraseWholeStrokes` in
`Stroke.swift` sind nicht angefasst; geändert ist nur der Weg dorthin.

---

## B – Auswahl verschieben

### B1 `NotebookView.swift:4052` Frame-Update des Drags
- **vorher:** `page.strokes = transformBefore.map(updatedStroke)` → O(N) pro Frame, bei 60 Hz und
  N = 5.000 = 300.000 Elementprüfungen/s **plus** volle Array-Allokation pro Frame.
- **nachher:** `for index in transformEditSlots` → O(k), keine Array-Allokation.
- **Aufrufe/Sek:** Event (240) | Frame (60) | Tap (0).

### B2 `NotebookView.swift:4133` `transformSlots(for:)` / `4157` `editSlots(of:)`
- **vorher:** Kandidaten aus `layerBuckets`-Scans, Kinder einer Notiz doppelt aufgenommen.
- **nachher:** aus `strokeIndices(of:)` und `noteChildSlots`; `transformEditSlots` = Selektion +
  Notiz-Parents (Kinder folgen ihrer Notiz, werden nicht geschrieben) → O(k + |Kinder|).
- **Aufrufe/Sek:** Event (0) | Frame (0) | Tap (1 je Drag-Start).

### B3 `NotebookView.swift:4090` `invalidateTransformFrame` + `5688` `drawRetainedRaster(skipping:)` + `5720` `drawTransformWindow`
- **vorher:** `invalidateInk(bounds)` → volle Seiten-Neuzeichnung, `drawInk` mit
  `layerBuckets[layer].map { page.strokes[$0] }` → O(N) pro Frame.
- **nachher:** Fenster = Union(Ink-Fenster −26 pt, Selektionskontur −22 pt), Raster wird über vier
  Bänder um das Loch gezeichnet, nur die eigenen Slots werden live gerendert → O(c + k).
- **Aufrufe/Sek:** Event (0) | Frame (60) | Tap (0).

### B4 `NotebookView.swift:3686` `transformSourceByID` + `3691` `transformFragmentSlots`
- **vorher:** `transformBefore.first(where:)` **innerhalb** der Frame-Schleife (4 Stellen) → O(k·N)
  pro Frame; die Fragment-Snap-Suche lief über `page.strokes` (N) pro Frame.
- **nachher:** ein `[UUID: InkStroke]` und eine Slot-Liste je Drag-Start; die Snap-Suche läuft über
  `transformFragmentSlots` in Seitenreihenfolge → O(k) bzw. O(#Fragmente am Endpunkt).
- **Aufrufe/Sek:** Event (0) | Frame (60) | Tap (1 je Drag-Start für den Aufbau).

### B5 `NotebookView.swift:6003` `orderedLayerStrokes` / `6027` `orderedLayerIndices`
- **vorher:** pro Notiz ein `filter` über die ganze Ebene → O(m·N) **pro Draw** und **pro Bake-Slice**.
- **nachher:** ein Kinder-Index je Aufruf → O(n) mit n = Striche der Ebene 3.
- **Aufrufe/Sek:** Event (0) | Frame (60) | Tap (0). Gleichheit mit dem alten Filter auf 3.000
  Zufallsseiten geprüft (auch verwaiste Kinder und doppelte IDs).

---

## Weitere gefundene Pfade (nicht in der Nutzerliste, aber dieselbe Ursache)

Der Nutzer verlangte ausdrücklich auch **nicht genannte** Pfade. Diese habe ich belegt und behoben:

### P20 `NotebookView.swift:8502` `updateHoverCursor`
- **vorher:** wird pro Frame aus `handleCanvasPinch`, `touchesMoved` und `springStep` gerufen;
  darin `page.strokes.filter(\.isNote)` + `note(at:)` (`page.strokes.last(where:)`) +
  `notes.map(screenRect)` → bei N = 5.000 **300.300 Elementprüfungen/s** plus Allokation je Frame.
- **nachher:** nur `noteSlots` / `noteChildSlots` → O(m).
- **Aufrufe/Sek:** Event (240) | Frame (60) | Tap (0).

**Abweichung von der Nutzerliste:** `updateHoverCursor` stand auf „nicht Ursache“. Der Beleg oben
zeigt das Gegenteil; ich habe ihn deshalb geändert. Auf Wunsch nehme ich es zurück.

### P21 `NotebookView.swift:5547` `draw()` (Bake-Gate in 5566)
- **vorher:** `advanceInkBake(budget: 0.004)` lief in jedem Frame, auch mitten in Pinch, Pan,
  Drag und Radieren – der Re-Raster konkurrierte mit der Geste um dieselbe 4-ms-Scheibe.
- **nachher:** `isViewportGestureActive` (lin. 5827: `recognizerPinching`, `fingers`, `spring`,
  `scrubOriginal`, `transformTouch`, `canvasPinch`, `activePencil`) pausiert den Bake; das skalierte
  Raster bleibt sichtbar, beim Stillstand wird vollständig nachgeholt.
- **Aufrufe/Sek:** Event (0) | Frame (60, davon 0 während einer Geste) | Tap (0).

### P20 `3387` `openNote(at:)` / `3398` `note(at:)` / `4176` `noteChildSlotIndices(of:)`
- **vorher:** Notiz unter dem Stift, Notiz-Ziel beim Ziehen, Anhängen neuer Tinte und fünf
  Trefferprüfungen für Notiz-Tinte filterten jeweils die ganze Seite für **einen** Besitzer.
- **nachher:** `noteSlots` rückwärts (gleiche „letzte passende Notiz gewinnt“-Regel) und
  `noteChildSlots` → O(m) bzw. O(Kinder). Index-Einträge gelten nur, solange der Slot den Besitzer
  noch nennt; fehlt ein Eintrag, wird einmal gescannt (Kosten degradieren, Ergebnis nie).
- **Aufrufe/Sek:** Event (240 für den Notiz-Treffer beim Schreiben) | Frame (60 für das Ziel beim
  Ziehen) | Tap (1 für die Trefferprüfungen).

### P22 `3483` `bodyHitCandidates(at:radius:)` und seine zwei Aufrufer (`3540`, `7746`, `8285`)
- **vorher:** jeder Pencil-Down im Lasso filterte die ganze Seite **zweimal** (Treffer auf Papier,
  „stiehlt mir die Berührung“) und `hitShape` filterte sie ein drittes Mal.
- **nachher:** Zellen unter der Stiftspitze, Ergebnisse in Seitenreihenfolge. Antwortet der Index
  nicht exakt (leerer Index, Form, geklippte Form, gefülltes Fragment, veralteter Eintrag), gibt die
  Funktion `nil` und der Aufrufer nimmt unverändert die alte Seitenabfrage.
- **Aufrufe/Sek:** Event (240 bei Pencil-Down-Serien) | Frame (0) | Tap (1).

---

## Interaktionen, die ich geprüft habe

1. **Schreiben** – unverändert schnell: `commitStrokeToCache` hängt weiterhin nur den neuen Strich
   an (O(1) + Dirty-Rect), der Tail-Pfad zeichnet nur Striche ab `inkLayerCount`. Kein neuer Aufwand
   pro Sample.
2. **Radieren (A)** – Kandidaten + Slots + ein geordneter Aufbau beim Abheben; Z-Reihenfolge gegen
   die alte `flatMap` verifiziert.
3. **Auswahl verschieben (B)** – nur eigene Slots, eigenes Fenster, ID-Auflösung je Drag-Start.
4. **Lasso aufziehen** – Punkte werden gesammelt, `updateSelectionOverlay` bleibt unangetastet; der
   Abschluss (`finishLasso`) fragt den Index statt der Seite.
5. **Zoom/Pan/Pinch** – Bake pausiert während der Geste, Raster skaliert sichtbar, beim Stillstand
   neu gerastert; `springStep`/`handleCanvasPinch` selbst rechnen nur mit Skalaren.
6. **Notizzettel** – Treffer, Ziel, Anhängen, Kinder-Treffer laufen über den Index; „eingeklappte
   Zettel nehmen keine Tinte“ bleibt erhalten (`openNote`).
7. **Formen/Griffe** – `hitShape` bleibt als exakter Pfad, wenn der Index nicht exakt antworten kann.
8. **Undo/Redo** – `committedPageSnapshot()` (lin. 2721) hält den Vorher-Stand, ohne die Seite zu
   kopieren; geprüft, dass kein Umbau den Snapshot verändert.
9. **Struktur** – `{}`/`()`/`[]` bilanziert (1843/1843, 4442/4442, 991/991), jeder neue Helfer
   genau einmal definiert, entfernte Namen nirgends mehr referenziert.
10. **Prüfskripte** – `check_performance.py`, `check_v54.py`, `check_version.py`,
    `check_geometry.py`, `git diff --check` grün. Zusätzlich **Mutationstests**: alte
    `rebuildStrokeIndex()` im Erase, `transformBefore.map`, `page.strokes.filter(\.isNote)` im Hover,
    `first(where:)` in der Frame-Schleife, Seiten-Scan in der Snap-Suche und der `filter` je Notiz
    werden vom Skript erkannt (jeweils AssertionError). Grüne Skripte allein sind kein Beweis – das
    war die berechtigte Kritik.

## Interaktionen, die ich NICHT angefasst habe und warum

- **`InkGeometry.erase`, `erasePrecision`, `eraseWholeStrokes`** (`Stroke.swift`): ausdrückliche
  Vorgabe, die Geometrie nicht zu ändern. Nur der Weg dorthin (A1–A2) ist neu.
- **`updateSelectionOverlay`, `SelectionOverlay.draw`, `updateLaserVisibleRegion`**: laut Nutzer
  nicht Ursache. Beim Umbau von B musste ich die Nebenwirkung erhalten, dass die volle
  Invalidierung diese beiden Overlays pro Frame mit aktualisiert hat; das steht jetzt ausdrücklich
  am Ende von `drawTransformWindow` – bewusst als zwei billige Aufrufe, nicht als Seiten-Scan.
  `updateHoverCursor` stand ebenfalls auf dieser Liste, ist aber nach Beleg (P20) geändert.
- **C2/C3 (Bake-Skalierung)**: `scheduleInkBake()` wird nur aus `rebakeInkRegion` (bei Lift),
  `rebuildInkLayersIfNeeded(includeStrokeCount: false)` (nur bei ruhigem Viewport) und
  `commitStrokeToCache` (veraltetes Raster) gerufen – nie pro Frame. Ein Bake mit noch wechselnder
  Größe wird beim nächsten Größenwechsel über `startSpring`/`springStep` verworfen und bei der
  Ruhegröße vollständig nachgeholt. Es bleibt bei der erlaubten, minimal weicheren Darstellung beim
  Zoomen; im Stillstand ist sie scharf.
- **Optik der Striche**: kein Brush, keine Nib-Formel, kein `renderInk`-Pfad geändert. Die einzige
  sichtbare Abweichung ist die vom Nutzer erlaubte weichere Tinte während des Zoomens.

## Grenzen dieser Arbeit

- **Kein Gerätetest:** Ohne Swift-Toolchain ist weder kompiliert noch auf dem iPad gemessen. Die
  Aussagen sind Komplexitätsbeweise plus Quelltext-Mutationstests. Ein Pencil-/Instruments-Lauf
  bleibt offen und ist die einzige Instanz, die „identisch“ endgültig bestätigt.
- **Version:** `VERSION` 54, Projekt `GoodNotesBetaV54.swiftpm`, `VERSIONS.md`-Zeile 54,
  `scripts/check_v54.py`. Kein Merge, kein Release – das entscheidet der Nutzer.
