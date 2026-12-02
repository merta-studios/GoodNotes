# Was wir hier erfolglos versucht haben zu beheben

Stand: Branch `arena/4bbdb475-goodnotes`, Version 53 (wiederhergestellt).
Dieses Dokument ist absichtlich ehrlich. Es sammelt, was NICHT funktioniert hat, damit der
nächste Versuch nicht dieselben Wege geht.

---

## 1. Das eigentliche Problem

**Ein Strich auf der Seite muss sich genauso anfühlen wie 5.000 Striche auf der Seite.**

Beim Schreiben ist das erreicht: Der Schreibpfad hängt genau einen Strich an einen
Ink-Cache an, seine Kosten hängen nicht von der Seitenmenge ab.

Nicht erreicht ist es bei allem, was eine bestehende Seite *anfasst*:

| Interaktion | Verhalten |
| --- | --- |
| Zoomen und Verschieben (Pinch/Pan) | ruckelt stark, wird mit dem Seiteninhalt schlimmer |
| Auswahl verschieben (Drag) | ruckelt stark, skaliert mit dem Inhalt |
| Lasso-Verschieben | ruckelt stark, skaliert mit dem Inhalt |
| Radieren | ruckelt stark, skaliert mit dem Inhalt |
| Schreiben, Stillstand | flüssig |

Je mehr Tinte auf der Seite liegt, desto schlimmer. Das ist der Kern: Die Arbeit dieser Gesten
hängt von der Seitenmenge ab, nicht von dem, was die Geste berührt.

## 2. Was wir geglaubt haben und was davon falsch war

- **„Die Bake-Phase ist schuld.“** Falsch. `scheduleInkBake()` wird nur beim Abheben, bei ruhigem
  Viewport und bei veraltetem Raster gerufen, nie pro Frame. Ein Bake mit noch wechselnder Größe
  wird beim nächsten Größenwechsel verworfen.
- **„Ein O(N)-Kandidaten-Superset reicht.“** Falsch. Es war real O(N²) und damit schlimmer als der
  Scan, den es ersetzen sollte.
- **„Grüne Prüfskripte beweisen etwas.“** Falsch. Die Skripte vergleichen Zeichenketten im Quelltext.
  Sie sind grün, während die App auf dem Gerät ruckelt – und sie waren grün, während die Änderungen
  neue Fehler eingebaut haben.
- **„Der Hover-Cursor ist nicht beteiligt.“** Falsch. Er lief pro Frame und filterte die ganze Seite
  nach Notizen.
- **„Nur die benannten Pfade zählen.“** Falsch. Der Lag saß auch in Pfaden, die niemand genannt
  hatte (Notiz-Treffer, Pencil-Down-Trefferprüfung, Notiz-Gruppierung im Draw).

## 3. Was tatsächlich umgebaut wurde – und warum es nicht gereicht hat

Der vollständige Umbau liegt in `arena/f5ab9c18-goodnotes` (Commits `bd04d63` bis `285fb02`,
gemergt als `c932d22`). Kurzfassung, damit der nächste Versuch nicht bei Null anfängt:

1. **Radieren:** Kandidaten über das Raum-Raster statt über die Seite; Fragmente werden während des
   Zugs in eigenen Slots geführt; ein geordneter Neuaufbau erst beim Abheben.
2. **Auswahl-Drag:** nur die eigenen Slots werden geschrieben, nur das eigene Fenster wird neu
   gezeichnet (Raster mit Loch).
3. **Hover/Notizen:** ein gepflegter Notiz-Index statt `filter` über die Seite.
4. **Bake:** pausiert, solange eine Geste den Frame besitzt.
5. **Trefferprüfungen:** Raster-Zellen unter der Stiftspitze statt Seitenfilter, mit Rückfall auf die
   exakte Abfrage.

**Warum das aus Nutzersicht gescheitert ist:**

- **Der Lag blieb.** Die Umbauten haben Seiten-Scans entfernt, aber die verbleibende Arbeit pro
  Frame war offenbar nicht der Flaschenhals. Ohne Gerätemessung wurde der falsche Teil optimiert.
- **Es kamen neue Fehler dazu.** Mindestens zwei davon waren echte Regressionen, nicht nur Theorie:
  - Doppelt gezeichnete Fragmente nach dem Radieren, weil ein geteilter Strich sowohl aus der Seite
    als auch aus seiner Gruppe gelesen wurde. Zusätzlich verlor ein *zweimal* geteiltes Fragment
    seine Position in der Zeichenreihenfolge.
  - Die Bedingung „eingeklappte Notizzettel nehmen keine Tinte“ fiel beim Umbau der Notizsuche
    heraus, wodurch eingeklappte Zettel neue Tinte angenommen hätten.
- **Das Vertrauen ist weg.** Berechtigt: Ein Umbau dieser Größe ohne Kompilierung und ohne
  Gerätetest ist ein Blindflug.

## 4. Was nie getestet wurde

Das ist der wichtigste Punkt für den nächsten Versuch.

- **Kein Swift-Compile in der Arbeitsumgebung.** Es gibt hier keine Swift-Toolchain; der
  iOS-Typecheck lief nur als CI-Workflow auf GitHub, nicht vor jedem Commit.
- **Kein Gerätetest.** Kein iPad, kein Pencil, keine Instruments-Messung. „Fühlt sich identisch an“
  kann nur dort festgestellt werden. Alles andere ist eine Vermutung mit Komplexitätsargument.
- **Keine Messung vor dem Umbau.** Es gab kein Profil, das zeigt, wo die Frame-Zeit wirklich
  hingeht. Damit wurde nach Bauchgefühl optimiert.

## 5. Was der nächste Versuch zuerst tun sollte

1. **Messen, bevor irgendetwas geändert wird.** Auf dem iPad mit Instruments: Time Profiler auf
   einer Seite mit ~5.000 Strichen, je eine Aufnahme für Pinch, Auswahl-Drag, Lasso-Drag und
   Radieren. Erst wenn der heiße Stack bekannt ist, lohnt ein Umbau.
2. **Eine Referenzzahl festlegen.** Z. B. „Frame-Zeit bei 5.000 Strichen ≤ 1,3 × Frame-Zeit bei
   1 Strich“ für jede der vier Gesten. Ohne diese Zahl ist „behoben“ nicht überprüfbar.
3. **Kleine Schritte, ein Commit pro Ursache, jeder auf dem Gerät geprüft.** Kein Umbau von
   fünf Pfaden in einem Durchgang.
4. **Optik und Geometrie tabu.** Kein Brush, keine Nib-Formel, kein `InkGeometry`-Eingriff.
5. **Prüfskripte nur als Regressionsschutz** verstehen, nie als Beweis. Sie prüfen Zeichenketten,
   nicht Verhalten.

## 6. Ausgangslage, auf der aufgesetzt werden kann

- Der Stand vor allen Änderungen ist wiederhergestellt (Version 53, `GoodNotesBetaV53.swiftpm`).
- Der gescheiterte Umbau bleibt einsehbar in `arena/f5ab9c18-goodnotes`; einzelne Ideen
  (Raster-Kandidaten für den Radierer, Notiz-Index) sind dort mit Begründung dokumentiert und
  lassen sich gezielt herausziehen – aber nur mit Messung davor.
- Der frühere Bericht mit allen Belegzeilen liegt in `AgentHistory/Agent1-P18-P22-Bericht.md`
  auf jenem Branch. Er beschreibt, *was geändert wurde* – nicht, dass es geholfen hat.

---

# Nachtrag Agent 7 (V131–V142): Die Verzögerung zwischen Tinte und Papier

Stand danach: **V130 wiederhergestellt** (`GoodNotesBetaV130.swiftpm`, `VERSION` = 130).
Der vollständige Verlauf steht in `AgentHistory/Agent7.txt`.

## Was das Ziel war

Nicht das Ruckeln (das war V130 und ist bestätigt), sondern: beim Verschieben und Zoomen läuft
**alles Gezeichnete** dem Papier hinterher – Tinte, Lasso, Griffe. Das Papier ist schnell.

## Was alles versucht wurde und nichts gebracht hat

### 1. Messen statt raten (V136–V141) – vier Sonden, vier Fehler in der Sonde

| Version | Fehler in der Messung selbst |
|---|---|
| V136 | `gap`/`dpr` waren `hypot(minX, minY)` = Abstand des Blattes vom View-Ursprung, **nicht** Tinte↔Papier. Die „p50 587 Punkte" waren die Seitenposition auf dem Schirm. |
| V136 | Spalte `scr` kam aus `scrollViewDidScroll`; ein Pinch löst den auch aus → „pinch 0" trotz aktivem Zoomen. |
| V137 | Build-Fehler: `let probeStart` doppelt deklariert (zweimal eingefügt, nicht geprüft). |
| V138 | Abtastung über `CADisplayLink`, während die Geometrie in `scrollViewDidScroll` gesetzt wird → **Phasenversatz statt Alter** gemessen. |
| V140 | Finger wurde nie erfasst (nur in `touchesMoved` gesetzt, der Tick läuft dazwischen). |

**Die Lehre, die wirklich zählt:** Aus Positionen lässt sich das Alter nicht herausrechnen, wenn
Abtastung und Setzung in verschiedenen Run-Loop-Zyklen laufen. Wer wieder messen will, setzt
**Zeitstempel am Entstehungsort**. Und: der Commit ist immer < 1 ms, ein Wert „bis zum Commit"
kann eine sichtbare Verzögerung grundsätzlich nicht zeigen.

### 2. Alle Timing- und Present-Experimente (V120–V141)

`presentsWithTransaction` mit `waitUntilScheduled()`, synchroner Present statt async,
Semaphore-Reihenfolge, Frames überspringen statt blockieren, sofort rendern statt auf den
eigenen DisplayLink vertagen, Viewport-in-Dokument. **Keines hat den Versatz entfernt.**

### 3. IOSurface-Experiment (V132–V134) – endgültig verworfen

In eigene IOSurfaces rendern und als `CALayer.contents` setzen, damit Bild und Geometrie in
derselben Transaktion committen. Drei Startabstürze hintereinander (V132, V133, V134).
V135 hat komplett zurückgebaut. **Nicht wieder vorschlagen, solange kein Stacktrace vorliegt.**

### 4. Der große Umbau (V142) – gescheitert

Tinte aus der Geschwisterposition in den Zoom-Container gelegt, damit Core Animation beide mit
demselben `transform` bewegt. Ergebnis laut Nutzer: **Flackern, Laggen, schlechte Qualität bei
Zoom, und bei viel Inhalt laggt es sofort extrem.**

Warum es scheiterte (für den nächsten Versuch):
- Großer Layer im `transform`-Container → Rasterung wird teuer, wo vorher eine kleine Bitmap
  verschoben wurde.
- `contentsScale`-Änderung während des Zooms → Drawable-Neuallokation pro Zoomschritt → Flackern.
- Harte Drawable-Grenze 4096 px → bei tiefem Zoom Hochskalierung → Unschärfe.
- Mehr Inhalt = mehr Layer im Container → das Laggen skaliert wieder mit dem Inhalt.

## Was die Messungen trotzdem Brauchbares ergeben haben

- `ageInk` = **0,44 ms**. Die Tinte wird aus frischer Geometrie gezeichnet. Die These „Tinte
  kommt aus veralteten Daten" ist **widerlegt**.
- Modell→Bildschirm = **16,70 ms** bei 60 Hz = genau eine Frame.
- Diese eine Frame trifft Papier und Tinte **gleich** (89 % der Zoom-Ticks, 55 % der Zieh-Ticks
  deckungsgleich). Sie ist also nicht die Ursache des Nachhinkens.
- **680 von 680** bewegten Ticks wurden gerendert. Kein Frame-Drop.
- Renderdauer **p50 0,42 ms, p99 0,68 ms**. Die GPU ist nicht die Bremse.
- Das Gerät meldet **60 Hz**, nicht 120. Der Code fordert an vier Stellen 120 an.

## Die eine Frage, die vor dem nächsten Eingriff geklärt werden muss

**Klebt das Papier am Finger, und nur der Inhalt ist hinterher? Oder läuft das Papier selbst
dem Finger nach?**

Das beantwortet kein Code und braucht kein Messgerät: Finger auflegen, langsam ziehen, hinsehen.

- Papier am Finger, nur Inhalt hinterher → die gemessene eine Frame ist der ganze Rest, und die
  Frage ist, ob eine Frame auf einem 60-Hz-Display überhaupt behebbar ist.
- Papier läuft selbst nach → die Baustelle ist der ScrollView bzw. die Geste, nicht die Engine.

Ohne diese Antwort ist jeder weitere Umbau ein Schuss ins Dunkle. Genau das waren V131–V142.
