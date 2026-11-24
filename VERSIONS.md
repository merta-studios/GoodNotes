# GoodNotes-Beta – Versionsverlauf

**Aktuelle Version: 73** (`VERSION` ist maßgeblich). V73 korrigiert die Stiftbreite unter 0,3 mm durch eine gemeinsame 0,05-Punkt-Untergrenze in Hover, Live- und committed Tinte, aktiviert hochauflösende Tiles in jeder Zoomstufe und rückt den Tape-Schatten auf 1,5 pt. Vorherige Versionen bleiben in der Historie.

| Version | Swift-Playgrounds-App | PR | Inhalt |
| --- | --- | --- | --- |
| 73 (aktiv) | `GoodNotesBetaV73.swiftpm` | offen | 0,1 mm stimmt jetzt in Hover, Live- und committed Tinte überein; hochauflösende PencilKit-Tiles bei jeder Zoomstufe gegen Weichzeichnung; Tape-Schatten 1,5 pt statt 3 pt. Nahtlose Übergabe und A+B nur beim Schreiben bleiben. iPad-/Pencil-Test ausstehend. |
| 72 | `GoodNotesBetaV72.swiftpm` | [#93](https://github.com/merta-studios/GoodNotes/pull/93) | Absturzfix: kein 2×-PencilKit-Canvas mehr, 3-Punkt-Anker im Normalraum für Transform >= 1 bis ~0,43 mm. Hover-Minimum 0,05 pt, damit 0,1/0,2 mm unterschiedlich aussehen. Frame-genauer Übergang, A+B nur beim Schreiben, Masken und 4× Oversampling bleiben. iPad-/Pencil-Test ausstehend. |
| 71 | `GoodNotesBetaV71.swiftpm` | [#92](https://github.com/merta-studios/GoodNotes/pull/92) | A+B nur beim Schreiben, Live-Übergabe im selben Frame wie der Tile-Tausch, 2× interne PencilKit-Geometrie und 4× Oversampling für ~0,62 mm Minimum und schärfere Kanten, gleichmäßige Masken für Tape/Marker und druckvariierter committed Bleistift. iPad-/Pencil-Test ausstehend. |
| 70 | `GoodNotesBetaV70.swiftpm` | [#91](https://github.com/merta-studios/GoodNotes/pull/91) | Alle committeten Striche zurück auf PencilKit; exakte MarkerNib-/TapeNib-Masken und geglättete Bleistiftmaske. Kein Flackern mehr: alte Tiles bleiben bis zum atomaren Tausch sichtbar, nur betroffene Tiles werden neu gerastert. 3× Oversampling und lineare Filter bleiben, Dev-Menü bleibt entfernt. iPad-/Pencil-Test ausstehend. |
| 69 | `GoodNotesBetaV69.swiftpm` | offen | PencilKit-Rendering auf Kugelschreiber/Füller/Pinsel/Draw Shape/runden Marker begrenzt; Bleistift, abgerundeter Marker und Tape als bildschirmscharfe Core-Graphics-Overlays, 3× Tile-Oversampling und lineare Filter, Dev-Menü entfernt. Kurze Qualitätsdelle beim Abheben bewusst unverändert. iPad-/Pencil-Test ausstehend. |
| 68 (aktiv) | `GoodNotesBetaV68.swiftpm` | [#89](https://github.com/merta-studios/GoodNotes/pull/89) | PencilKit-Kalibrierung über gerasterten Alphakern statt renderBounds, Force 1.0 und Licht-Trait für korrekte Farben; 2× Tile-Oversampling für schärfere Kanten. iPad-/Pencil-Sichtprüfung ausstehend. |
| 67 (zurückgenommen) | `GoodNotesBetaV67.swiftpm` | [#86](https://github.com/merta-studios/GoodNotes/pull/86); Rücknahme in [#87](https://github.com/merta-studios/GoodNotes/pull/87) | Ersetzte die sichtbare PencilKit-Projektion durch einen gemeinsamen Core-Graphics-Pfad für Live-/committed Tinte, begrenzte Zoom-Tiles (1,08×, 3.072 Pixel, 96 MiB) und trennte Diagnose vom „…“-Button. Der Wiederherstellungs-PR setzte den Stand auf V66 zurück. |
| 67 (aktiv) | `GoodNotesBetaV67.swiftpm` | [#88](https://github.com/merta-studios/GoodNotes/pull/88) | PencilKit-Projektion misst je Ink-Art eine sichtbare Ankergröße via `PKStroke.renderBounds` und überträgt die app-eigene Nibbreite über `PKStroke.transform` in die gerenderte Tinte: keine unsichtbaren dünnen Kugelschreiber mehr, keine systematische Unterbreite, keine Sättigung bei großen Breiten. Alle Stiftarten, Tape-Schatten und Zoom-Tiles bleiben erhalten. iPad/Pencil-Sichtprüfung ausstehend. |
| 66 | `GoodNotesBetaV66.swiftpm` | [#85](https://github.com/merta-studios/GoodNotes/pull/85); Wiederherstellung in [#87](https://github.com/merta-studios/GoodNotes/pull/87) | PencilKit-Projektion gleicht per `PKStroke.renderBounds` lokale Punktgrößen an und korrigiert Kugelschreiber, runden/abgerundeten Textmarker, Pinsel, Füller und Tape; Tape bleibt opak. Zoom-Tiles erhalten 8-%-Oversampling bei unveränderten 96-MiB-/3.072-Pixel-Grenzen. Buntstift und Live-/Pan-/Zoom-Eingabe bleiben unangetastet. iPad/Pencil-Renderqualität und Laufzeit noch nicht validiert. |
| 65 | `GoodNotesBetaV65.swiftpm` | [#81](https://github.com/merta-studios/GoodNotes/pull/81) / wiederhergestellt in [#83](https://github.com/merta-studios/GoodNotes/pull/83) | Live-Tinte bleibt während des Pencil-Kontakts im alten Core-Graphics-Vektorpfad und wird erst beim Abheben in PencilKit umgewandelt; committed PencilKit-Inhalt wird bei Vergrößerung in speicherbegrenzten Viewport-Tiles hochaufgelöst neu gerastert. iPad/Pencil-Verhalten und Laufzeit noch nicht validiert. |
| 64 | `GoodNotesBetaV64.swiftpm` | [#80](https://github.com/merta-studios/GoodNotes/pull/80) | Kugelschreiber-Mindestbreite und druckunabhängige PencilKit-Breite; explizite Monoline-Querschnitte für Füller/abgerundeten Marker, Bleistift-Druckbaseline, Antialiasing sowie verzögerte Live-zu-committed-Übergabe; indexierte Lasso-Kontur und Sample-Array-arme Coverage-Prüfung. Statische Verträge und GitHub-CI bestanden; iPad/Pencil/Runtime-Performance nicht validiert. |
| 63 | `GoodNotesBetaV63.swiftpm` | [#79](https://github.com/merta-studios/GoodNotes/pull/79) | Behebt den Swift-Compilerfehler bei beiden `PKInk`-Aufrufen: `InkType` wird ohne Argumentlabel übergeben; eine Regression-Prüfung schützt die Initializersignatur. Die PencilKit-Projektion und Eingabelogik bleiben unverändert. Statische Prüfung bestanden; Swift-Build und iPad-/Pencil-Verhalten nicht validiert. |
| 62 | `GoodNotesBetaV62.swiftpm` | [#78](https://github.com/merta-studios/GoodNotes/pull/78) | Projiziert die session-lokalen `InkStroke`-Samples zur Anzeige auf nicht interaktive PencilKit-Flächen; Pencil-Touch, Stroke-Modell, Custom-Lasso, Notizzettel und Overlays bleiben app-eigen. Keine Speicherung oder Migration von Zeichnungen. Statische Prüfung bestanden; Build und iPad-/Pencil-Verhalten nicht validiert. |
| 61 | `GoodNotesBetaV61.swiftpm` | [#77](https://github.com/merta-studios/GoodNotes/pull/77) / wiederhergestellt in [#82](https://github.com/merta-studios/GoodNotes/pull/82), durch [#83](https://github.com/merta-studios/GoodNotes/pull/83) wieder abgelöst | Korrigiert das 100-ms-Framebudget, behält kürzlich verlassene Tiles bis zur geschätzten LRU-Speichergrenze, beschränkt Vorabrasterung auf ein fehlendes Rand-Tile pro Leerlauf-Frame und hängt neue Striche ohne Clear/Replay an sichere Tile-Layer an. V60-iPad-Befunde dokumentiert; Laufzeitverbesserung und Flackerfreiheit erst auf dem iPad verifizierbar. V61 enthält bewusst **kein** PencilKit; der PencilKit-Umbau beginnt mit V62. |
| 60 | `GoodNotesBetaV60.swiftpm` | [#76](https://github.com/merta-studios/GoodNotes/pull/76) | Erweitert die Diagnose zu einem Render-Dev-Menü: drei Qualitätsregler, Framebudget-Auswertung je Reglerkombination UND Interaktionspfad, rohe Einzelereignisse für jeden Strich-/Tile-/Lasso-Renderaufruf, per Werkzeug/Stil verteilte Strich-/Samplezahlen und sichtbare Raumindex-Kandidaten. Eine spätere iPad-Aufnahme fand einen 100-ms-Frameziel-Fehler; Auswertung/Cache-Nachbesserung in V61. |
| 59 | `GoodNotesBetaV59.swiftpm` | [#75](https://github.com/merta-studios/GoodNotes/pull/75) | Fügt einen teilbaren Laufzeit-Diagnosemodus hinzu; begrenzt Tile-Auflösungs-Upgrades auf einen Tile pro Leerlauf-Frame, verschiebt hochaufgelöstes Rasterisieren aus aktiven Gesten und verarbeitet Pencil-Radier-Sweeps gebündelt. Echte iPad-Laufzeitdaten stehen noch aus. |
| 58 | `GoodNotesBetaV58.swiftpm` | [#74](https://github.com/merta-studios/GoodNotes/pull/74) | Ersetzt das seitenweite Ink-Backing durch einen begrenzten viewportbasierten Tile-Cache mit lokaler Reparatur und räumlichen Kandidaten; iPad-/Pencil-Verhalten und Laufzeit-Performance ausstehend. |
| 57 | `GoodNotesBetaV57.swiftpm` | [#68](https://github.com/merta-studios/GoodNotes/pull/68) | Zoom/Pan zeigen das feste CGLayer-Backing statt alte Vektorstriche erneut zu rasterisieren; Änderungen reparieren nur den geänderten Bereich samt räumlich gefundenen Überlappungen. iPad-Test ausstehend. |
| 56 | `GoodNotesBetaV56.swiftpm` | [#67](https://github.com/merta-studios/GoodNotes/pull/67) | Verzögert viewportabhängige Rasterarbeit bis zum Ende von Pinch/Pan und nutzt räumliche Kandidaten für lokale Trefferprüfungen; iPad-Leistungsmessung ausstehend. |
| 1 | `GoodNotesBetaV1.swiftpm` | [#5](https://github.com/merta-studios/GoodNotes/pull/5) | Erste benannte Beta-Version: schlankere Leisten, glattere Striche, Zoom-Gummiband und leere schwebende Zusatzleiste. |
| 2 | `GoodNotesBetaV2.swiftpm` | [#6](https://github.com/merta-studios/GoodNotes/pull/6) | Statusabstand, nach innen gerundete Ecken, konstante Pencil-Schattenbreite und kleinere leere weiße Bar. |
| 3 | `GoodNotesBetaV3.swiftpm` | [#7](https://github.com/merta-studios/GoodNotes/pull/7) | Nach außen gewölbte, niedrigere Bars, andockbare Zusatzleiste, Pencil-Schatten auch über Bedienelementen, Zeichnen/Radieren über Blattrand und Halten zur Formerkennung. |
| 4 | `GoodNotesBetaV4.swiftpm` | [#8](https://github.com/merta-studios/GoodNotes/pull/8) | Playgrounds-Compilerkorrektur: designated UIKit-Initialisierer und vereinfachte Swift-Typprüfung im Stroke-Modell; Funktionen von V3 bleiben erhalten. |
| 5 | `GoodNotesBetaV5.swiftpm` | [#9](https://github.com/merta-studios/GoodNotes/pull/9) | Viertelkreis-Bar-Ecken nach Nutzerskizze, echte kurze tangentiale Schatten-Schultern, Dock-Zonen und Vorschau, stabiler Canvas, verdeckte Randtinte, Rechtecke/Polylinien und geometrisches Einrasten. |

| 6 | `GoodNotesBetaV6.swiftpm` | [#10](https://github.com/merta-studios/GoodNotes/pull/10) | Größere zweite Bar/Icons, neue feste Undo-/Redo-Bar (je 30 Zeichen-/Radieraktionen), breitere Dockzonen, Pencil-Vorschau-Schutz, achsenparallele bidirektionale Rechtecke, Form-/Kurvenfilter und 45°-Linienraster. |

| 7 | `GoodNotesBetaV7.swiftpm` | [#11](https://github.com/merta-studios/GoodNotes/pull/11) | Feinere Linienklassifizierung, weichere Außenkanten, neue App-Grafik, animierter werkzeugspezifischer Radierer-Dock mit Modus-/Größenwahl, Popovers und gespeicherten Einstellungen. |

| 8 | `GoodNotesBetaV8.swiftpm` | [#12](https://github.com/merta-studios/GoodNotes/pull/12) | Dunkelmodus für UI-Flächen, Futura-Halbfett, echter Liquid-Glass-Schließen-Button auf iPadOS 26, kompakte Größenwahl, farbige Radierer-Icons, Pencil-Button-Feedback und schnellere Bar-Animation hinter der zweiten grünen Bar. |

| 9 | `GoodNotesBetaV9.swiftpm` | [#13](https://github.com/merta-studios/GoodNotes/pull/13) | Originalfarbige Tool-Icons auch im Dunkelmodus, nativer Glas-Button, zentrierte Pfeil-Popovers, offenbleibende Typwahl, robustere Linienerkennung, kräftiger abgestufte Radierergrößen, 46-Punkt-Bar und Undo-/Redo-Glow. |

| 10 | `GoodNotesBetaV10.swiftpm` | [#14](https://github.com/merta-studios/GoodNotes/pull/14) | Präzises geometrisches Radieren, geschützte Stifte, erweiterte Einstellungen, rücknehmbare Seitenleerung, Dockpräferenzen, Undo-Zeitleiste und vorbereitete Pencil-Squeeze-Leiste. |

| 11 | `GoodNotesBetaV11.swiftpm` | [#15](https://github.com/merta-studios/GoodNotes/pull/15) | Überarbeitetes Undo-Scrubbing, Dock-Layout, Formklassifizierung und Auswahl-/Lasso-Werkzeuge. |

| 12 | `GoodNotesBetaV12.swiftpm` | [#16](https://github.com/merta-studios/GoodNotes/pull/16) | Swift-Kompilierfehler durch Dezimalzahl ohne führende Null in der 45°-Rotationseinrastung behoben. |

| 13 | `GoodNotesBetaV13.swiftpm` | [#17](https://github.com/merta-studios/GoodNotes/pull/17) | Undo-Haltegeste, Lasso-Design und -Einstellungen, Auswahl-/Formtransformationen, native Aktionen und Bildschirmfoto. |

| 14 | `GoodNotesBetaV14.swiftpm` | [#18](https://github.com/merta-studios/GoodNotes/pull/18) | Lasso-/Undo-Interaktion, Auswahl, Zoom und Papier-Trägheit sowie vorbereitete Navigation in Bars 1 und 2. |

| 15 | `GoodNotesBetaV15.swiftpm` | [#19](https://github.com/merta-studios/GoodNotes/pull/19) | Neue Stiftfamilien, Bar-3-Paletten und Interaktionskorrekturen. |
| 16 | `GoodNotesBetaV16.swiftpm` | [#20](https://github.com/merta-studios/GoodNotes/pull/20) | Swift-Playgrounds-Korrekturen: Menükallback, UIKit-Button-Konfigurationen und vereinfachte Typprüfung. |
| 17 | `GoodNotesBetaV17.swiftpm` | [#21](https://github.com/merta-studios/GoodNotes/pull/21) | Kleinere Icons/Farben, Punktzeichnen, Undo-Auswahl, Zeichen-Cache und animierte Stift-Popovers. |
| 18 | `GoodNotesBetaV18.swiftpm` | [#22](https://github.com/merta-studios/GoodNotes/pull/22) | Größere und neu gezeichnete Icons, scharfe Zeichnung, flüssigere Stifte/Slider, Bar-3-Farben und echte Popover-Seiten. |

| 19 | `GoodNotesBetaV19.swiftpm` | [#23](https://github.com/merta-studios/GoodNotes/pull/23) | Halbierte Radierfläche, inkrementeller Ink-Cache, stabilisierte Stifte, durchgehender Marker, Bleistiftkörnung, neue Icons, animiertes Dock/Popover, Farb- und Dickenbedienung. |

| 20 | `GoodNotesBetaV20.swiftpm` | [#24](https://github.com/merta-studios/GoodNotes/pull/24) | UIKit-Compilerkorrektur: `gestureRecognizerShouldBegin` in `NotebookView` überschreibt die geerbte `UIView`-Methode ausdrücklich. |

| 21 | `GoodNotesBetaV21.swiftpm` | [#25](https://github.com/merta-studios/GoodNotes/pull/25) | Feste minimale Bar-3-Breite, reparierte Dock-/Farbgesten, sichtbares Nachglätten, größere Vorschauen/Fenster/Slider, Schatten und Blattwerk-Icons mit Hell-/Dunkel-Varianten. |

| 22 | `GoodNotesBetaV22.swiftpm` | [#26](https://github.com/merta-studios/GoodNotes/pull/26) | Paletten- und Bar-3-Layout, Kontur-Popover, Stiftwechsel, Live-Stabilisierung, gedrehte Formen, Formradierer und Lasso-Ausfüllen. |

| 23 | `GoodNotesBetaV23.swiftpm` | [#27](https://github.com/merta-studios/GoodNotes/pull/27) | Bar-2-Hover, Popover-Konturen/Animation, Palettenbedienung, Bar-3-Wechsel, Pencil-Spitze, Vierecke und Auswahl-/History-Gesten überarbeitet. |
| 24 | `GoodNotesBetaV24.swiftpm` | [#28](https://github.com/merta-studios/GoodNotes/pull/28) | Bar‑2‑Hover, Bar‑3‑Breite/Typanimationen, Popover/Farben, Verlauf, Lasso und Form-/Radierfragmente überarbeitet. |
| 25 | `GoodNotesBetaV25.swiftpm` | [#30](https://github.com/merta-studios/GoodNotes/pull/30) | Fenstergrößen/Schließanimation, Bar‑2‑Auswahl und Hover, Lasso-Unterseitenwechsel, native Glasbuttons und Live-Stabilisierung korrigiert. |
| 26 | `GoodNotesBetaV26.swiftpm` | [#31](https://github.com/merta-studios/GoodNotes/pull/31) | Kompaktere Stift- und Farbfenster, Haptik/Animationen, Lasso-Auswahl, Beta-Icons, Zoom/Pan und Dynamic Optionen. |
| 27 | `GoodNotesBetaV27.swiftpm` | [#32](https://github.com/merta-studios/GoodNotes/pull/32) | Swift-Compilerkorrektur im Dickenregler (explizites `self`) und Entfernung einer ungenutzten PenDock-Konstante; keine funktionalen Änderungen. |
| 28 | `GoodNotesBetaV28.swiftpm` | [#33](https://github.com/merta-studios/GoodNotes/pull/33) | Lasso-Unterseiten/Griffe, Bar-3-Auswahl und Hover, Paletten-Haptik/Reset, Auswahl-Icons und Menü, Dickenregler, Mustervorschau und Zoomgrenze. |
| 29 | `GoodNotesBetaV29.swiftpm` | [#34](https://github.com/merta-studios/GoodNotes/pull/34) | Lasso-Rückkehr und stabile Fragmentgriffe, Druckfeedback, Farbfeld-Schließen, Dickenregler, sanfter Zoom, Kontur-Radierer und gemeinsamer abgerundeter Markerquerschnitt mit Pencil-Roll. |
| 30 | `GoodNotesBetaV30.swiftpm` | [#35](https://github.com/merta-studios/GoodNotes/pull/35) | Lasso-Animation/echte Formfragmente und Schließen, Haptik, UI/Drag, persistente Stiftprofile und Draw Shape, anderes Blattwerk-Formenicon sowie neigungs- und druckabhängiger Buntstift. |
| 31 | `GoodNotesBetaV31.swiftpm` | [#36](https://github.com/merta-studios/GoodNotes/pull/36) | Palm-Abwehr, zyklisch verbundene geradlinige Formfragmente und Endpunkt-Snap, Dock-/Haptik- und Icon-Korrekturen sowie Marker-, Buntstift- und Tape-Vorschau und Tape-Kontur. |
| 32 | `GoodNotesBetaV32.swiftpm` | [#37](https://github.com/merta-studios/GoodNotes/pull/37) | Swift-Typprüfung durch aufgeteilte Ausdrücke entlastet; private hochgeladene Farbpaletten-Screenshots aus dem Repository entfernt (Farbwerte bleiben erhalten). |
| 33 | `GoodNotesBetaV33.swiftpm` | [#38](https://github.com/merta-studios/GoodNotes/pull/38) | Überlange Typprüfung in `NotebookView.swift` durch explizite Dock-Breiten, getrennte Formgriff-Bearbeitung und kurze Auswahl-/Zeichenausdrücke entlastet. |
| 34 | `GoodNotesBetaV34.swiftpm` | [#39](https://github.com/merta-studios/GoodNotes/pull/39) | Durch iOS-SDK-Compilerdiagnose ermittelte V31-Typprüfungsblockade bei `NotebookView.swift:81` behoben: Lasso-/Radierer-Popover-Elemente ohne heterogene Array-Verkettung zusammengesetzt; macOS-iOS-Typprüfung ergänzt. |

| 35 | `GoodNotesBetaV35.swiftpm` | [#40](https://github.com/merta-studios/GoodNotes/pull/40) | Navigation/Bar 3, Form-Snapping, Stiftoptionen/Haptik, Buntstift, Tape, Textmarker und Pinsel überarbeitet; Original-G04-Icon übernommen. |

| 36 | `GoodNotesBetaV36.swiftpm` | [#41](https://github.com/merta-studios/GoodNotes/pull/41) | Pinch/Lasso/Form- und Stiftwechsel korrigiert; G01-Originalicon, Füll-UI, Marker, Buntstift, Tape und Pinsel verbessert. |

| 37 | `GoodNotesBetaV37.swiftpm` | [#42](https://github.com/merta-studios/GoodNotes/pull/42) | Zweifinger-Zoom, Formketten und Dock-Geste sowie Stift-, Marker-, Buntstift-, Tape- und Pinselkorrekturen. |

Eine Version ist der **gemergte PR-Stand**, nicht ein frei erfundener Tag. Zur Wiederherstellung die tatsächliche PR-Nummer und ihren Merge-Commit über `gh pr view <Nummer> --json mergeCommit` ermitteln und dessen Dateistand auf dem *aktuellen* Arbeitsbranch als neuen PR gegen `main` bringen. Die Versionszahl und der Projektname werden dabei zurückgesetzt; die spätere Git-Historie bleibt zur Nachvollziehbarkeit erhalten. Doppelt vergebene Versionsnummern nach einer Wiederherstellung werden durch ihre PR-Nummern unterschieden, die aktive Fassung steht in der Einleitung und in der PR-Spalte.

**Wiederhergestellte Versionslinie 65:** PR [#81](https://github.com/merta-studios/GoodNotes/pull/81) (Merge-Commit `60e4eb5`) ist der jüngste Stand vor dem Rücksprung; dauerhafter Snapshot der aktiven Fassung ist der Merge-Commit `a30722e` von PR [#83](https://github.com/merta-studios/GoodNotes/pull/83). PR [#82](https://github.com/merta-studios/GoodNotes/pull/82) hatte auf V61 (PR [#77](https://github.com/merta-studios/GoodNotes/pull/77), ohne PencilKit) zurückgesetzt; PR [#83](https://github.com/merta-studios/GoodNotes/pull/83) aktiviert den vollständigen V65-Snapshot wieder, inklusive `PencilKitProjectionView.swift`, `SelectionCoverage.swift`, `scripts/check_v63.py`, `scripts/check_v64.py`, `scripts/check_v65.py` und den zugehörigen CI-Verträgen. Die V62–V64-Snapshots und der V61-Rücksprung bleiben unverändert in der GitHub-Historie.

| 38 | `GoodNotesBetaV38.swiftpm` | [#43](https://github.com/merta-studios/GoodNotes/pull/43) | Bedienung, neue Platzhalterwerkzeuge und Füller |

| 39 | `GoodNotesBetaV39.swiftpm` | [#44](https://github.com/merta-studios/GoodNotes/pull/44) | Formen und Formketten, Stift- und Dockbedienung, leeres Laser-Popover, Pipetten-Lupe, Lasso-Stiftdicke/Punktmodus sowie Buntstift-, Pinsel-, Füller- und Dickenansichten überarbeitet; iPad-Test steht aus. |

| 40 | `GoodNotesBetaV40.swiftpm` | [#45](https://github.com/merta-studios/GoodNotes/pull/45) | Korrekturen an Stiftbedienung, Formen, Zeichenwerkzeugen und Lasso; iPad-Validierung ausstehend. |

| 41 | `GoodNotesBetaV41.swiftpm` | [#46](https://github.com/merta-studios/GoodNotes/pull/46) | Werkzeug- und Formbedienung, Laserpointer und Rendering-Korrekturen; iPad-Test ausstehend. |

| 42 | `GoodNotesBetaV42.swiftpm` | [#48](https://github.com/merta-studios/GoodNotes/pull/48) | Pencil-Bedienung, Auswahl und Notizzettel-Farbleiste; iPad-Test ausstehend. |
| 43 | `GoodNotesBetaV43.swiftpm` | [#49](https://github.com/merta-studios/GoodNotes/pull/49) | Geräte-Nachbesserungen: Bar-2-Stiftfamilie/Persistenz, Snap-Feedback, Dock-Drag, Auswahl- und Fensterbedienung, Füller/Buntstift, Laser, Pipettenhinweis und Notizzettel-Farben; Pencil-Test ausstehend. |

| 44 | `GoodNotesBetaV44.swiftpm` | [#50](https://github.com/merta-studios/GoodNotes/pull/50) | Notizzettel-Modell und Auswahl-/Squeeze-/Haptik-/Zeichenkorrekturen; Gerätevalidierung ausstehend. |
| 45 | `GoodNotesBetaV45.swiftpm` | [#51](https://github.com/merta-studios/GoodNotes/pull/51) | Geräte-Nachbesserungen: Fenster, Dock, Hover, Lasso/Laser, Notizzettel und vorbereitete Bilder-/Objekte-Fenster; iPad-Test ausstehend. |

| 46 | `GoodNotesBetaV46.swiftpm` | [#52](https://github.com/merta-studios/GoodNotes/pull/52) | Geräte-Nachbesserungen an Fenster-/Dock-/Hover-Pfaden, Lasso/Notizzettel, Laser, Radierer und Squeeze; iPad-Test erforderlich. |
| 47 | `GoodNotesBetaV47.swiftpm` | [#53](https://github.com/merta-studios/GoodNotes/pull/53) | Gerätefeedback zu Fenster-Toggle, Dock, Zeichenwerkzeugen, Lasso/Notizzetteln, Laser und Squeeze; Pencil-Gerätetest weiterhin erforderlich. |

| 48 | `GoodNotesBetaV48.swiftpm` | [#54](https://github.com/merta-studios/GoodNotes/pull/54) | Geräte-Nachbesserungen für Bar-3-Fenster, Dock, Stifte, Laser/Lasso, Zettel, Radierer und Squeeze; iPad/Pencil-Test erforderlich. |

| 49 | `GoodNotesBetaV49.swiftpm` | [#55](https://github.com/merta-studios/GoodNotes/pull/55) | Nachbesserung nach erneuten iPad-/Pencil-Meldungen zu Dock, Haptik, Lasso/Laser, Vorschauen und Notizzettel; Geräteprüfung weiterhin erforderlich. |

| 50 | `GoodNotesBetaV50.swiftpm` | [#56](https://github.com/merta-studios/GoodNotes/pull/56) | Geräte-Nachbesserungen: Dock-Haltepunkt, Werkzeugwechsel, Füller, Tape, Laser, Hover und Zettel; Pencil-/iPad-Test ausstehend. |

| 51 | `GoodNotesBetaV51.swiftpm` | [#57](https://github.com/merta-studios/GoodNotes/pull/57) | Geräte-Nachbesserungen für Dock-Rückkehr, Füller-Hover/Druck, Tape-Vorschau, Laser-Sperrflächen und Zettel-Punktbearbeitung/Falte; iPad/Pencil-Test ausstehend. |
| 52 | `GoodNotesBetaV52.swiftpm` | [#58](https://github.com/merta-studios/GoodNotes/pull/58) | Füller-Druckbereich, Tape-Vorschau, Snap-Raster, rotierte Auswahlgriffe, Laser-Abdeckung und Zettel-Anker/Falz nachgeschärft; iPad/Pencil-Test ausstehend. |
| 53 | `GoodNotesBetaV53.swiftpm` | [#59](https://github.com/merta-studios/GoodNotes/pull/59) | Dirty-Rects und inkrementell aktualisierte CGLayer-Ink-Caches; iPad/Pencil- und Instruments-Messungen ausstehend. |

| 54 | `GoodNotesBetaV54.swiftpm` | [#65](https://github.com/merta-studios/GoodNotes/pull/65) | DEBUG-Gestenprofil für Pinch, Pan, Auswahl-Drag und Radieren; Gerätetest ausstehend. |

| 55 | `GoodNotesBetaV55.swiftpm` | [#66](https://github.com/merta-studios/GoodNotes/pull/66) | Sichtbaren DEBUG-HUD und Capture-Code entfernt; Radiereränderungen pro Touch-Sample räumlich eingegrenzt und bis zum Loslassen gestaged; Auswahl-Drag nutzt gecroppten Hintergrund plus Live-Overlay; Notiz-/Hoverpfade indexiert; Pan/Pinch vermeidet unnötige Hover-/Laserarbeit. iPad/Pencil-Test erforderlich. |
