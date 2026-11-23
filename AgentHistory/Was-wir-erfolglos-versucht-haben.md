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
