# Was-wir-versucht-haben — und was davon noch offen ist

**Stand: V130** (`GoodNotesBetaV130.swiftpm`, `VERSION` = 130).
Dieses Dokument ist absichtlich ehrlich.

> ⚠️ **Wichtiger Hinweis zum Ursprung dieses Dokuments**
> Der erste Teil („Was wir erfolglos versucht haben") stammt von **Agent 1** und beschreibt den
> Stand um **V53**. Das dort beschriebene Problem — *„Zoomen und Verschieben ruckelt, wird mit
> dem Seiteninhalt schlimmer"* — ist **behoben**. Es wurde durch die Metal-GPU-Engine gelöst, die
> alles flüssig macht.
>
> **Der Text wird trotzdem nicht gelöscht**, weil er beschreibt, welche Wege nicht funktioniert
> haben. Diese Wege bleiben falsch, auch wenn das eine Problem gelöst ist. Wer sie erneut geht,
> verliert nur Zeit.

---

# TEIL A — Gelöst: das Ruckeln ist weg

## Was das Problem war

Ein Strich auf der Seite musste sich genauso anfühlen wie 5.000 Striche. Beim reinen Schreiben war
das erreicht, aber jede Geste, die eine bestehende Seite *anfasste*, hing an der Seitenmenge:
Pinch, Pan, Auswahl-Drag, Lasso-Drag, Radieren.

## Status: gelöst durch die Metal-GPU-Engine

Die Engine zeichnet die Tinte über die GPU statt über Core-Graphics-Pfade. Committete Geometrie
liegt in persistenten GPU-Chunks, Live-Arbeit läuft über kleine dynamische Arenen. Die Kosten
einer Geste hängen damit nicht mehr an der Zahl der Striche, sondern an dem, was sichtbar ist.

**Belegt durch Messungen aus Agent 7 (V136–V140):**

| Größe | Wert |
|---|---|
| Renderdauer | p50 **0,42 ms**, p99 0,68 ms |
| Gerenderte Frames während Bewegung | **680 von 680** Ticks |
| Frame-Drops | keine |

Die GPU ist also nicht die Bremse — sie ist der Grund, warum es überhaupt schnell ist.

## Was in Teil B trotzdem stehen bleibt

Die Liste der Widerlegungen (Punkt 2) und die Liste der Sackgassen (Punkt 3) sind weiterhin
gültig. Sie handeln nicht von der Engine, sondern von Denkfehlern, die unabhängig davon gelten.

---

# TEIL B — Die Sackgassen, die ungültig bleiben

*Ursprünglich von Agent 1, geprüft und bestätigt von Agent 7.*

## 1. Was wir geglaubt haben und was davon falsch war

- **„Die Bake-Phase ist schuld."** Falsch. `scheduleInkBake()` wird nur beim Abheben, bei ruhigem
  Viewport und bei veraltetem Raster gerufen, nie pro Frame.
- **„Ein O(N)-Kandidaten-Superset reicht."** Falsch. Es war real O(N²) und damit schlimmer als der
  Scan, den es ersetzen sollte.
- **„Grüne Prüfskripte beweisen etwas."** Falsch. Sie vergleichen Zeichenketten im Quelltext. Sie
  sind grün, während die App auf dem Gerät ruckelt — und sie waren grün, während Änderungen neue
  Fehler eingebaut haben.
- **„Der Hover-Cursor ist nicht beteiligt."** Falsch. Er lief pro Frame und filterte die ganze
  Seite nach Notizen.
- **„Nur die benannten Pfade zählen."** Falsch. Der Lag saß auch in Pfaden, die niemand genannt
  hatte.

## 2. Die Umbauten, die das Ruckeln NICHT behoben haben

Der vollständige Umbau liegt in `arena/f5ab9c18-goodnotes` (Commits `bd04d63` bis `285fb02`,
gemergt als `c932d22`). Kurzfassung:

1. **Radieren:** Kandidaten über das Raum-Raster statt über die Seite; Fragmente in eigenen Slots.
2. **Auswahl-Drag:** nur eigene Slots, nur eigenes Fenster neu zeichnen.
3. **Hover/Notizen:** gepflegter Notiz-Index statt `filter` über die Seite.
4. **Bake:** pausiert, solange eine Geste den Frame besitzt.
5. **Trefferprüfungen:** Raster-Zellen unter der Stiftspitze statt Seitenfilter.

**Warum das aus Nutzersicht scheiterte:** Der Lag blieb. Die Umbauten haben Seiten-Scans entfernt,
aber die verbleibende Arbeit pro Frame reichte weiterhin nicht. Erst die GPU-Engine hat es gelöst.

## 3. Was der nächste Versuch zuerst tun sollte

1. **Messen, bevor irgendetwas geändert wird.** Ein Profil zeigt, wo die Frame-Zeit hingeht.
   Ohne Messung wird nach Bauchgefühl optimiert — das ist hier oft genug passiert.
2. **Eine Referenzzahl festlegen.** Ohne diese Zahl ist „behoben" nicht überprüfbar.
3. **Kleine Schritte, ein Commit pro Ursache, jeder auf dem Gerät geprüft.**
4. **Optik und Geometrie tabu.** Kein Brush, keine Nib-Formel, kein `InkGeometry`-Eingriff.
5. **Prüfskripte nur als Regressionsschutz** verstehen, nie als Beweis.

## 4. Grenzen der Arbeitsumgebung

- **Kein Swift-Compile in der Arbeitsumgebung.** Es gibt keine Swift-Toolchain; ein Typecheck lief
  nur als CI-Workflow auf GitHub, nicht vor jedem Commit.
- **Kein Gerätetest.** Kein iPad, kein Pencil, keine Instruments-Messung. „Fühlt sich identisch an"
  kann nur dort festgestellt werden. Alles andere ist eine Vermutung.
- **Keine Messung vor dem Umbau.** Damit wurde nach Bauchgefühl optimiert.

---

# TEIL C — Das aktuelle Problem: alles läuft dem Blatt hinterher

**Das ist der offene Punkt. Er hat mit Teil A nichts zu tun.**

## Das Symptom

Beim **Verschieben und Zoomen** läuft **alles Gezeichnete** dem Papier hinterher:

- die Tinte
- die Lasso-Umkreisungen
- die Griffe
- das Lineal
- alles, was auf der Seite liegt

Das **Blatt selbst ist schnell**. Nur der Inhalt kommt verzögert nach. Der Nutzer beschreibt es
genau so: *„alles außer das Papier, selbst Lasso Umkreisungen und alles, das dem Papier verzögert
hinterher rutscht."*

Es ist **inhaltsunabhängig**: es passiert auch bei wenig Inhalt.

## Was daran schon gemessen wurde (Agent 7, V136–V140)

Alle Messungen wurden auf dem Gerät gemacht und sind belegt:

| Frage | Antwort | Beleg |
|---|---|---|
| Kommt die Tinte aus veralteten Daten? | **Nein** | `ageInk` = 0,44 ms (p50) |
| Ist die GPU zu langsam? | **Nein** | Renderdauer p50 0,42 ms, p99 0,68 ms |
| Gehen Frames verloren? | **Nein** | 680 von 680 bewegten Ticks gerendert |
| Wie groß ist die Verzögerung Modell→Schirm? | **16,70 ms** = genau eine Frame | bei 60 Hz |
| Trifft diese eine Frame nur einen der beiden? | **Nein, beide gleich** | 89 % der Zoom-Ticks und 55 % der Zieh-Ticks deckungsgleich |

**Das ist der wichtigste Befund:** Die eine Frame Verzögerung trifft Papier und Tinte **gleich**.
Damit ist sie nicht die Erklärung für „der Inhalt hinkt dem Papier hinterher" — denn dann müsste
das Papier der Tinte voraus sein, und das ist es messbar nicht.

## Was bereits versucht wurde und NICHTS gebracht hat

Alle folgenden Punkte wurden gebaut, gemergt und auf dem Gerät getestet. **Keiner hat geholfen.**

### a) Sämtliche Timing- und Present-Experimente (V120–V141)

- `presentsWithTransaction = true` mit `waitUntilScheduled()` + `present()`
- synchroner Present statt asynchronem
- Semaphore-Reihenfolge vor/nach `nextDrawable()`
- Frames überspringen statt den main thread blockieren
- **V141:** Tinte sofort rendern statt auf den eigenen `CADisplayLink` zu vertagen
- Geometrie pro Tick direkt aus dem Viewport setzen

**Nicht wieder versuchen.** Der Grund steht oben: die eine Frame, um die es dabei immer ging,
trifft beide Seiten gleich.

### b) IOSurface-Experiment (V132–V134) — endgültig verworfen

Idee: in eigene IOSurfaces rendern und das fertige Bild als `CALayer.contents` setzen, damit Bild
und Geometrie in derselben Core-Animation-Transaktion committen.

**Drei Startabstürze hintereinander.** V135 hat komplett zurückgebaut.
**Nicht wieder vorschlagen, solange kein Stacktrace vorliegt** — ohne Gerät nicht reproduzierbar.

### c) Der große Umbau (V142) — gescheitert

Die Analyse war: die Tinte liegt als **Geschwister** des ScrollViews, das Blatt **darin**. Also
zwei Mechanismen, zwei Zeitachsen. Der Umbau hat die Tinte in den Zoom-Container gelegt.

**Ergebnis laut Nutzer: Flackern, Laggen beim Verschieben und Zoomen, schlechte Qualität bei
Zoom, und bei vielen Seiteninhalten laggt es sofort extrem.**

Warum es scheiterte:

| Symptom | Ursache |
|---|---|
| Laggen | großer Layer im `transform`-Container → Rasterung wird teuer, wo vorher eine kleine Bitmap verschoben wurde |
| Flackern | `contentsScale`-Änderung während des Zooms → Drawable-Neuallokation pro Zoomschritt |
| Unschärfe | harte Drawable-Grenze 4096 px → Hochskalierung bei tiefem Zoom |
| Lag skaliert mit Inhalt | mehr Layer im Container → genau das alte Grundproblem zurück |

**Fazit: der Umbau der View-Hierarchie ist auf diesem Gerät nicht der Weg.**

---

# TEIL D — Die eine Frage, die vor dem nächsten Eingriff geklärt werden muss

**Klebt das Papier am Finger, und nur der Inhalt ist hinterher?
Oder läuft das Papier selbst dem Finger nach?**

Das beantwortet kein Code, und es braucht kein Messgerät:

> Finger auflegen, **langsam** ziehen, und hinsehen, ob der Finger auf dem Papier bleibt.

Die Antwort entscheidet alles:

- **Papier klebt am Finger, nur der Inhalt ist hinterher** → die gemessene eine Frame ist der
  ganze Rest. Dann ist die Frage, ob eine Frame auf einem 60-Hz-Display überhaupt behebbar ist,
  und ob das wahrgenommene Nachhinken nicht eher an der Trägheit des Inhalts liegt.
- **Papier läuft selbst nach** → die Baustelle ist der ScrollView bzw. die Geste, nicht die
  Engine und nicht die Tinte. Dann ist die Engine unschuldig und muss nicht angefasst werden.

Ohne diese Antwort ist jeder weitere Umbau ein Schuss ins Dunkle. Genau das waren V131–V142:
zwölf Versionen, alle an der falschen Stelle.

---

# TEIL E — Was NICHT angefasst werden darf

## Die Stift-Stabilisierung (bestätigt, eingefroren)

Der Nutzer hat diese Werte ausdrücklich als korrekt bestätigt. Sie stehen in
`NotebookView.swift`, Funktion `stabilizeCurrentStroke(amount:)`:

```swift
radius       = round(clamped * 24.0 / 100.0)     // stabilizationRadius(for:)
t            = min(1.0, max(0.0, amount / 100.0))
firstWeight  = 0.96 * t
secondWeight = 0.90 * t
```

**Warum diese Form:** Die alte Abbildung verdoppelte den Slider und quetschte ihn durch zwei
Bereiche (`3 + e/10` gedeckelt bei 12, dann weiter bis 24). 45 % und 50 % ergaben denselben
Radius, und oberhalb ~50 % wurde der Radius größer als ein Buchstabe — die Linie verlor die Form.
Die lineare Form hat keinen Knick und keine Untergrenze, und 100 % ist bitgleich zum bisherigen
Vollwert.

## Die Metal-Engine — Regeln, die nicht gebrochen werden dürfen

1. **Semaphore VOR `nextDrawable()` nehmen.** Andersherum wird der Drawable-Pool ausgehungert und
   ProMotion auf 60 Hz heruntergezogen.
2. **Nie den main thread blockieren, um auf einen Drawable zu warten.** Wenn alle drei in Flight
   sind: dieses Frame überspringen, nicht warten.
3. **`layoutSubviews` darf nur EINMAL existieren.** Ein doppeltes hat in V133 den Build zerlegt.
4. **Drawable-Größe deckeln.** Wer `bounds` vergrößert, muss die Drawable-Größe begrenzen, sonst
   fordert ein tiefer Zoom eine unmögliche Allokation. Genau das war der Absturzgrund V132–V134.
5. **`layer.contents` auf einem CAMetalLayer: nie wieder.**
6. **`MetalInkContext.shared` ist failable, Shader-Fehler gehen nur nach `NSLog`.** Ein Fehler dort
   ist auf dem Gerät unsichtbar und führt zu einem stillen Fallback.

## Nicht anfassen (ausdrückliche Anweisung)

`MetalInkShaders.swift`, `MetalPageScene.swift` (Pipelines, Shader, Stencil-States),
`SelectionOverlay.swift`, `SelectionGeometry.swift`, `SelectionCoverage.swift`.

---

# TEIL F — Vollständiger Chatverlauf

Der Chatverlauf mit Agent 7 (V131–V142) liegt in **`AgentHistory/Agent7.txt`**. Dort steht
Version für Version, was versucht wurde, was gemessen wurde und was gescheitert ist.

**Einschränkung, ehrlich gesagt:** Ich kann den Chat **nicht wortwörtlich** wiedergeben. Die
Konversation läuft über eine Sitzung, die mir nur in zusammengefasster Form vorliegt; ich habe
keinen Zugriff auf den Originaltext der Nachrichten. Was in `Agent7.txt` steht, ist eine
**Rekonstruktion aus dem Gedächtnis der Sitzung**: die Entscheidungen, die Messwerte, die
Fehleinschätzungen und die Reihenfolge der Versionen sind korrekt, aber die Formulierungen des
Nutzers sind sinngemäß, nicht wörtlich.

**Für den Repository-Besitzer:** Wenn der vollständige Original-Chatverlauf erhalten bleiben soll,
muss er hier nachträglich eingefügt werden. Der Platz dafür ist `AgentHistory/Agent7.txt`.
