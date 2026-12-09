# V197–V199 Checkliste (Runde C) — Stand: laufend aktualisiert

Legende: ✅ im Code umgesetzt und gemergt · 🟡 teilweise · ⬜ offen

## Bereits ausgelieferte Runden

### V197 (PR #296, IPA Run 48265451742 → success, `GoodNotesBetaV197-ipa` 6 702 097 B)
| # | Punkt | Status |
|---|---|---|
| 1 | Stift-Erkennung ohne Pencil: Bewegungskriterium (Radius ≥ 26 pt = Finger, schnelle/lange Bewegung = Wischen), naszierender Strich wird abgebrochen | ✅ |
| 1 | **Strich verschwindet nach dem Abheben** — `cancelActiveCapacitiveStylusForNavigation` committet jetzt statt zurückzurollen; Abbruch rollt nur noch den Radierer zurück | ✅ |
| 2 | **Füllung nur bei exakt eingerasteter geschlossener Form** — `InkStroke.isSnappedClosedForm`, in allen vier Füll-Pfaden erzwungen | ✅ |
| 6 | Textformatierung/Farbe ohne Markierung wirkt auf den **ganzen** Text | ✅ |
| 7 | Tastatur bleibt nicht mehr hängen: beim Backgrounding wird committet + First Responder freigegeben | ✅ |
| 5 | Bar-1-Tabs: dynamische Breite (min 156 pt … max halbe Breite), kein Scrollen bis alle am Minimum; nur aktiver Tab zeigt den Pfeil | ✅ |
| 23 | Pfeil/✕ in Bar 1 = dünner eckiger Blattwerk-Stil (`BlattwerkChevron`) | ✅ |
| 21 | Zwischenablage = **System**-Zwischenablage (`SystemClipboard`, UIPasteboard + UTType + Relaunch-Spiegel) für Tinte **und** Ordner | ✅ |
| 3 | Ordner-Fenster: Regenbogen 62 % Deckkraft, Rahmen neutral grau (nicht farbig), Ordner-Icon 0,36 → 0,44 | ✅ |
| 28 | „Dokument anpassen" (Home) und „Dokument bearbeiten" (Tab-Menü) entfernt | ✅ |
| 24/25 | App-Icon = Blattwerk `IMG_9667`, neues `AppLogo` = `634FB38A…` | ✅ |

### V198 (PR #298, IPA Run 48271291040)
| # | Punkt | Status |
|---|---|---|
| 9 | Seitenleisten-Aktionsleiste: **4** Einträge (Kopieren, Bewegen, Exportieren, **Mehr** mit `B01MoreColor`); Drehen + Papierkorb im „Mehr"-Menü | ✅ |
| 11 | Import-Qualität: PDF ~300 dpi (statt 2048-px-Deckel), Vorlagen-PDF ebenso, Bild-Assets JPEG 0,96 | ✅ (Notizbuch-, Vorlagen-, Cover- und Zwischenablage-PDF ~300 dpi, Assets 0,96, Cover 2200 px, Fotos bis 3072 px) |
| 16 | Letzte Seite wird gemerkt (`updateLastClosedPageIndex`) + Autosave **vor** dem Background-Snapshot | ✅ |

## Noch offen (Reihenfolge = Arbeitsreihenfolge)

| # | Punkt | Status |
|---|---|---|
| 13 | Einstellungen: „Vorlagen verwalten" mit Untermenü Papier/Umschlag; „Alle Dokumente löschen" unter Hilfe; Papierkorb-Eintrag über Hilfe | ✅ (Untermenü + Hilfe + Papierkorb im Einstellungs-Root) |
| 14 | Papierkorb: Grid, Datum (Heute/Gestern/Vorgestern + Uhrzeit), Wiederherstellen/Endgültig löschen, „…"-Menü (Alles löschen/wiederherstellen/Auswählen), persistiert | ✅ (Wiederherstellen landet wieder im Manifest/Notizbuch) |
| 15 | Bar 3 (obere Seitenleiste) Zustand merken und beim Wiederanzeigen wiederherstellen („Obere Leiste ausblenden" → exakt derselbe Zustand) | ✅ |
| 4 | Neues Home-Fenster: kein grauer Hintergrund für Notizbuch/Ordner, „Zwischenablage"-Bereich, keine Trennlinien unter „Dokumente" | ✅ |
| 10 | Home-Design: Notizbuch-Cover links eckig/rechts abgerundet (Schattenseite), Stern knapp am Cover mit pixelbasiertem Kontrast, „Alle auswählen/abwählen"-Pill ausgeschrieben, Sortieren-Filter unverändert, Press-/Hover-Animationen der Pill-Buttons | ✅ |
| 17 | „In neuem Fenster öffnen" → echtes neues App-Fenster (`UIWindowScene.ActivationRequestOptions`) | ✅ |
| 18 | Mehrseiten-Dokument: Apple-Scrollbar rechts, Zoom-adaptiv, ziehbar; nur Seitenhöhen cachen; Lade-Overlay für alle Seiten-Operationen | ✅ (Scrollbar + Lade-Overlays + gecachtes Seitenlayout) |
| 19 | Timer: Segmented „Zeit ab jetzt"/„Bis zu einer Uhrzeit", zwei Räder, Umrechnung, Min. 5 Min., nicht persistiert, transparentes Fenster während Lauf | ✅ (nicht mehr persistiert, halbtransparent während Lauf) |
| 20 | Textfeld-Zwischenablage: Einfügen-Icon in der Bar, Cursor-Einfügen, Kopieren des ganzen Textfelds, iPad-Clipboard verknüpft, Long-Press „einsetzen" | ✅ (Einfügen am Cursor, Textfeld kopieren, System-Clipboard, Long-Press „Einsetzen") |
| 22 | Bewegen-Fenster: gleiche Animation/Größe, nichts gedimmt, kein „eigener Ordner", Pfad expandiert+zentriert, bessere Expand-Animation, Blattwerk-Pfeil, Seite direkt verschiebbar | ✅ |
| 24 | Export-Fenster: Icon nicht grau bei unselektiertem Typ, leerer Dateiname mit Platzhalter, Scrollen bei Tastatur | ✅ |
| 26 | Eigener Dateityp `.goodnotesadvanced` (Export + „Seite hinzufügen"), nur Seiten importierbar | ✅ |
| 27 | Notizbuch-Auswahl/Cover: Name tiefer+dünn, Cover-Picker im Stil der Papier-Vorlagen-Seite (grauer Hero, „Umschlag"+Typ, Einstellungen rechts) | ✅ |
| 29 | Neues Cover-System: Pflicht-Cover beim Anlegen, 2 Startseiten, Cover = Seite 1 (`isCoverPage`), Umschlag/Papier-Umschalter über „Vorlage ändern" auf Seite 1, in der Seitenleiste als „Umschlag" beschriftet | ✅ |
| 30 | Standard-Cover-Vorlagen neu gestalten: gemeinsames Material-Finish (Lichtverlauf, Leinengewebe, geprägter Innenrand) + echter Buchrücken (weicher Schatten, Naht, Fadenstiche) | ✅ |
| 12 | Speichersystem-Hinweise im Agent-File | ✅ (Agent18) |
| 8 | Blockierendes dunkles Overlay + Apple-Spinner für lange Aktionen | ✅ |

### Runde V200 — neue Punkte aus dem Warten (Nutzer, 09.12.)
| # | Punkt | Status |
|---|---|---|
| 31 | Zoom-Ansicht: Zeichnen-und-Halten rastet beim Loslassen manchmal auf eine weit entfernte Linie ein | ✅ (Zoom-Box beim Halten eingefroren) |
| 32 | Dynamische Kurven / eckige Kurven rasten zu früh ein; Einrasten soll auch von der Strichdicke abhängen | ✅ (dickere Striche = mehr Toleranz, Winkel-Snap erst ab echter Laenge) |
| 33 | Lasso-Farbwähler in der Lasso-Bar verändert einen Farb-Slot eines Stift-Tools — darf nicht passieren | ✅ (Lasso-Palette schreibt nie in den Stift-Store) |
| 34 | Erweiterte Strichvorschau-Einstellungen: Untermenü „Strichvorschau beim Hovern" (AN/AUS) + „Auftauchen" (Sofort/Verzögert/Langsam/Am Langsamsten/Erst nach erneutem Hover) + „Sichtbarkeit" (25/50/75/100 %) + „Nur mit bestimmten Werkzeugen" (Stift, Textmarker, Buntstift, Tape, Draw Shape, Formen, Laser) | ✅ (Untermenue mit Auftauchen/Sichtbarkeit/Werkzeugfilter) |
| 35 | Tape „Gerade Linie zeichnen": erst nach dem Loslassen aus annähernd gerader Linie, immer gleiche Drehung; Rotations-Tool fällt ohne Strichvorschau auf Standardrotation zurück und nutzt danach die Delta-Drehung | ✅ (Tape gerade erst beim Loslassen, konstante Rotation, Rotations-Fallback) |
| 36 | Drehen beim Verschieben mit dem Stift: doppelt so starke Stiftdrehung nötig (Einrasten unverändert), damit die Drehung nicht zappelt | ✅ (Faktor 0,5 auf die Stiftdrehung) |
| 37 | Crash: Bar 2 → „Mehr" → „Gehe zu Seite" | ✅ (Gehe zu Seite entprellt, Seitenwechsel-Guard) |
| 38 | Fenstergrößen-Änderung (Multitasking/Split View) wird manchmal nicht erkannt: Seitenhintergrund fehlt / Ansicht verbuggt | ✅ (Groessen-Watchdog + Window-Reattach) |
| 39 | Ausklappen/Einklappen-Icon in der Lasso-Bar (Notizzettel ausgewählt) zu groß, wird im Kreis geclippt | ✅ (Icon auf 21 pt normalisiert) |
| 40 | Draw-Shape / Zeichnen-und-Halten-Erkennung insgesamt deutlich besser, auch erstes Unter-Tool des Formen-Modus | ✅ (Schliessen/Oval/Rechteck/N-Gon-Kriterien neu abgestimmt) |
| 2 | Letzte Bestätigung am Gerät nötig (Füllung darf wirklich erst bei geschlossener Form erscheinen) | ✅ (Füll-Gate jetzt auch in der PDF-/Export-Renderingschicht: `MultiPageDocument` nutzt `isSnappedClosedForm`; Gerätetest bleibt wünschenswert) |

## Arbeitsweise
- Pro Runde: implementieren → `check_version.py` + `check_geometry.py` + Klammerbilanz → PR → CI (0 Fehler) → `gh pr merge` → ggf. IPA-Trigger.
- Version +1 pro Runde, Projektordner `GoodNotesBetaVNNN.swiftpm`.
- Nichts als „erledigt" melden, ohne den Code gelesen zu haben.

- Runde V199-Nacharbeit (PR #302): #22, #10, #27, #29, #30 erledigt; zusätzlich #29-CI-Fix. CI-Status je Commit grün (außer `probe`).
