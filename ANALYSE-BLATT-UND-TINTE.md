# Analyse: Warum Blatt und Tinte nicht zusammenkommen

Stand V141. Nach 20 Versionen, in denen am Symptom gearbeitet wurde.

---

## 1. Der Befund

Die beiden Dinge, die zusammenbleiben sollen, leben an **zwei verschiedenen Orten im View-Baum** und werden deshalb von **zwei verschiedenen Mechanismen** bewegt:

```
NotebookView
├── fingerScrollView            ← das Blatt lebt HIER drin
│   └── fingerScrollContent     ← das, was gezoomt wird
│       ├── pageShadowsContainer
│       └── activePaperSheet    ← DAS BLATT
│           └── activePaperTemplateView
└── metalCanvasView             ← die Tinte lebt HIER, als Geschwister
    (frame = bounds, also nur das Sichtfenster)
```

`NotebookView.swift:2319` und `:2331`:

```swift
fingerScrollView.addSubview(fingerScrollContent)      // Blatt drin
insertSubview(fingerScrollView, at: 0)

insertSubview(metalCanvasView, aboveSubview: fingerScrollView)   // Tinte draußen
```

Das ist der ganze Fehler. Alles andere ist Folge.

### Warum das zwangsläufig auseinanderläuft

**Das Blatt** ist eine fertige Bitmap in einem `UIScrollView`. Wenn gescrollt oder gezoomt wird, ändert UIKit `contentOffset` bzw. `zoomScale`. Core Animation verschiebt und skaliert das ganze Layer-Dreieck in **einer** Transaktion. Das kostet nichts, läuft im Compositor, und es gibt keinen Zwischenschritt, in dem es falsch sitzen könnte.

**Die Tinte** ist ein `CAMetalLayer`, der **nicht** im ScrollView liegt. Er bewegt sich nicht mit. Damit die Tinte dem Blatt folgt, muss bei jeder Bewegung:

1. `syncMetalCanvasGeometry` aus dem Scroll-Callback aufgerufen werden,
2. die Modellwerte `pan`/`zoom` nachgeführt werden,
3. die Blattposition im View-Raum neu berechnet werden (`pageFrame`),
4. ein Metal-Frame mit dieser Position neu gezeichnet,
5. dieser Frame pünktlich zum selben Vsync wie das Blatt auf den Schirm kommen.

**Schritt 5 ist der, der nie zuverlässig gelingt.** Und er kann es prinzipiell nicht: eine GPU-Frame ist ein asynchroner Vorgang mit eigener Warteschlange, das Verschieben einer Bitmap ist ein synchroner Attribut-Commit. Zwei Mechanismen, zwei Zeitachsen, ein sichtbarer Versatz — bei jedem Versuch, ihn wegzurechnen, bleibt ein Rest.

### Die Messungen belegen genau das

| Messung | Ergebnis | Bedeutung |
|---|---|---|
| V136 | — | Spalten falsch beschriftet, unbrauchbar |
| V138 | Tinte 52 % eine Frame hinten, Blatt 58 % | Sonde tastet phasenversetzt, kann es nicht auflösen |
| V139 | `ageInk` **0,44 ms** | Die Geometrie ist frisch — nicht das Problem |
| V140 | Modell→Schirm **16,70 ms** = exakt 1 Frame | Es fehlt genau ein Vsync, und zwar auf beiden Seiten |
| V140 | Zoomen 89 % deckungsgleich, Ziehen 55 % | zwei Codepfade, zwei unterschiedliche Reste |
| V141-Daten | **31 % der Ticks: Blatt aktuell, Tinte 1 Frame dahinter**, p50 12,75 pt | der Versatz ist real und messbar |

Die entscheidende Zeile ist `ageInk = 0,44 ms` zusammen mit „31 % eine Frame hinten". Die Daten sind frisch, die Kodierung passiert sofort — **und trotzdem kommt das Bild einen Vsync später an als das Blatt.** Genau das ist der Preis dafür, dass die Tinte außerhalb des ScrollViews liegt: sie muss durch die GPU, das Blatt nicht.

### Warum 20 Versionen das nicht gelöst haben

Weil alle 20 Versionen an Schritt 5 gearbeitet haben: Drawable-Präsentation, `presentsWithTransaction`, Semaphore-Reihenfolge, IOSurface, DisplayLink-Nachführung, Present-Timing. Das sind alles Versuche, **zwei Mechanismen zu synchronisieren, die nicht synchron sein können.**

Der Code trägt die Spuren davon:

| Maschinerie | Vorkommen |
|---|---|
| `pan`/`zoom`-Modell nachführen | 15 |
| `presentation()`-Abfragen | 14 |
| Settle-/Spring-Erkennung | 28 |
| eigener Spring-Loop | 6 |
| `syncMetalCanvasGeometry`-Aufrufe | 8 |

Das ist keine Render-Engine. Das ist ein **Nachführsystem für ein Blatt, das sich selbst schon bewegt.**

---

## 2. Der Plan

**Eines ändern: die Tinte dorthin legen, wo das Blatt liegt.**

Der `metalCanvasView` wird ein Kind von `fingerScrollContent` — also **im** ScrollView, an derselben Stelle in der Hierarchie wie `activePaperSheet`. Damit bewegt Core Animation Blatt und Tinte mit **demselben** `transform`, in **derselben** Transaktion, aus **derselben** Quelle.

Danach gilt:

| | heute | nachher |
|---|---|---|
| Wer bewegt das Blatt | Core Animation | Core Animation |
| Wer bewegt die Tinte | Metal, jeden Frame neu | **Core Animation, dasselbe `transform`** |
| Anzahl Zeitachsen | 2 | **1** |
| Möglicher Versatz | strukturell vorhanden | **strukturell ausgeschlossen** |

Das ist keine Optimierung. Es ist die Beseitigung der Ursache.

### Was ausdrücklich NICHT angefasst wird

Sie haben es klar gesagt, und der Plan hält sich daran:

- **`MetalInkShaders.swift`** — Shader, Pipelines, Stencil-States: unverändert
- **`MetalPageScene.swift`** — Szene, Projektion, Culling: unverändert
- **`MetalVectorCanvasView`** — Zeichenweg, Drawable-Handling, MSAA: unverändert
- **`SelectionOverlay.swift`, `SelectionGeometry.swift`, `SelectionCoverage.swift`**: unverändert
- **Die Metal-Engine selbst bleibt, wie sie ist.** Sie zeichnet weiterhin genau dasselbe. Nur ihr Standort ändert sich.

Der Unterschied ist ausschließlich: **wer die Koordinaten des Fensters bestimmt.** Bisher rechnet `NotebookView` bei jedem Tick aus, wo das Blatt gerade ist, und schiebt das Ergebnis in die Kamera-Matrix. Künftig macht das Core Animation, weil die Tinte im selben Container liegt wie das Blatt.

---

## 3. Der eine technische Haken — und warum er kein Problem ist

Ein `CAMetalLayer` mit fester Größe würde beim Zoomen mitgezogen und **mit skaliert** — die Tinte würde unscharf.

Die Lösung ist im vorhandenen Code schon vorhanden. `updateDrawableSizeIfNeeded` (`MetalVectorCanvasView.swift:506`) setzt die Drawable-Größe aus `bounds × contentsScale`. Wenn die Tinte im Zoom-Container liegt und ihre `bounds` in **Dokumentpunkten** angegeben werden, dann gilt:

```
Drawable-Pixel = Dokumentpunkte × contentsScale × zoomScale
```

`contentsScale` kann auf jeder Zoomstufe nachgezogen werden. Damit rendert die Engine **immer in Zielauflösung**, egal wie weit hineingezoomt ist — sie zeichnet nur einen größeren Bereich, weil mehr Blatt sichtbar ist. Das ist genau die Arbeit, die sie heute schon macht; heute bekommt sie zusätzlich das Verschieben obendrauf.

Der vorhandene Tiefenpuffer, das Culling über `visibleRefRect` und die MSAA-Ziele hängen alle an `drawableSize` und skalieren mit. Kein Shader muss angefasst werden.

---

## 4. Umsetzung in vier Versionen

Jede Version ist einzeln prüfbar und lässt sich einzeln zurücknehmen. Kein großer Umbau in einem Schritt — das war der Fehler bei V132–V134.

### V142 — Tinte in den Zoom-Container, Rendering einfrieren

- `metalCanvasView` wird Kind von `fingerScrollContent` statt Geschwister von `fingerScrollView`
- `frame` und `bounds` in **Dokumentpunkten** (die Maße des `documentLayout.contentSize`)
- Die Kamera-Matrix bekommt **neutrale** Fensterkoordinaten — die Position kommt jetzt vom `transform` des Containers
- **Der Zeichenweg bleibt identisch.** Keine Shader-, keine Pipeline-, keine Szene-Änderung
- `pan`/`zoom` bleiben als Modell erhalten (Lasso, Hover, Text brauchen sie weiter)

**Prüfpunkt:** Sitzt die Tinte an der richtigen Stelle? Ist sie scharf? Ruckelt es?

Das ist die riskante Version. Wenn sie scheitert, wird sie komplett zurückgenommen und der Plan endet hier — dann bleibt nur die Aussage, dass die Architektur nicht anders geht.

### V143 — die Nachführ-Maschinerie stilllegen

Erst **nachdem** V142 bestätigt ist. Alles, was nur existierte, um die Tinte dem Blatt nachzuführen, wird abgeschaltet:

- `sheetFrameForInk` / `isCoreAnimationSettling`-Sonderpfade
- Present-Tracking-`CADisplayLink` (`metalPresTrack…`)
- der Settle-Zweig in `syncMetalCanvasGeometry`

Das ist der Punkt, an dem der Versatz **nicht mehr repariert, sondern nicht mehr möglich** ist. Bis hierhin war er nur kleiner.

**Prüfpunkt:** Ist der Versatz weg — auch beim Zoomen über die Kante und beim Nachfedern?

### V144 — Zeichnen mit dem Stift

Der Stiftpfad (`renderNow(syncWithTransaction: false)` beim Zeichnen) muss prüfen, ob die neue Koordinatenlage die Stiftlatenz verändert. Die Engine bleibt unangetastet; nur die Fensterkoordinaten werden korrekt übergeben.

**Prüfpunkt:** Fühlt sich Schreiben gleich an? Keine Regression.

### V145 — Aufräumen

Toter Code aus dem Nachführsystem entfernen, Messsonde auf das reduzieren, was noch gebraucht wird.

---

## 5. Das Risiko, offen gesagt

Das ist ein Umbau der View-Hierarchie, kein Einzeiler. Realistisch kann dabei kaputtgehen:

1. **Tinte unscharf beim Zoomen** — dann stimmt die `contentsScale`-Nachführung nicht. Behebbar.
2. **Tinte an falscher Stelle** — dann ist die Matrix-Übergabe falsch. Behebbar, aber es kann eine zweite Version kosten.
3. **Ruckeln** — dann ist der Zoom-Container mit dem großen Layer überfordert. Das wäre der ernste Fall.

Punkt 3 ist der Grund, warum V142 allein kommt: Wenn es dort ruckelt, ist der Ansatz für dieses Gerät nicht tragfähig, und ich sage das dann, statt weiter zu basteln.

Was **nicht** passieren kann: dass die Metal-Engine selbst schlechter wird. Sie zeichnet dasselbe wie heute.

---

## 6. Warum das die richtige Antwort auf Ihre Frage ist

Sie haben gefragt, wie das Blatt endlich mit dem Rest klar kommt, und dass die GPU-Engine bleiben soll, wie sie ist.

Beides steckt in einem Satz: **Die Engine ist nicht das Problem, ihr Standort ist es.** Solange die Tinte außerhalb des Containers liegt, in dem das Blatt sich bewegt, müssen zwei Systeme aufeinander warten, die nicht aufeinander warten können. Kein Timing-Trick löst das — 20 Versionen sind der Beweis.

Die Engine bleibt. Die Shader bleiben. Die Zeichenwege bleiben. Es ändert sich, in welchem Container sie liegt.
