# V15 – Arbeitscheckliste

Die Reihenfolge ist bewusst Modell → Interaktion → UI → Prüfung. `[x]` heißt umgesetzt und statisch geprüft; Hardwareverhalten bleibt bis zum iPad-Test offen.

- [x] V14-Korrekturen: Undo-Griff abrunden und magnetisch zwischen Trennlinien; Halten in aktiver Auswahl ohne Menü; Kopieren/Duplizieren mit echter Vordergrundmaskierung.
- [x] Neue Bar-Buttons: eigenes größeres „…“, kein klebender Grauzustand, umgekehrte rechte Reihenfolge, farbige/weiße Assets, Hover/Klick/Haptik und kurze weiße Rückmeldung ohne Werkzeugwechsel; Haus kleiner/höher.
- [x] Bildschirmfoto als zentriertes quadratisches Fenster vor abgedunkeltem Hintergrund, inklusive Zoom, Teilen und Fotos.
- [x] Duplizieren/Einsetzen aktiviert unmittelbar „Größe anpassen“; Pencil-Rotationsraster mit haptischer Rückmeldung.
- [x] Begrifflichkeiten und bestätigte Design-/Interaktionsregeln in `AGENTS.md` festhalten.
- [x] Modell für Hauptstift (Kugelschreiber/Füller/Pinsel), Textmarker, Bleistift, Tape, Draw Shape, getrennte Einstellungen/Größen/Farbsets, Formfüllung und Persistenz.
- [x] Zeichnen/Erkennen/Layering: Werkzeuge mit Druck/Neigung/Roll, Formhalten/Füllen, Textmarker hinten, Tape oben mit ein-/ausblendbarer Maske und Lasso-Reveal; Radierer-/Lasso-Filter getrennt nach Stift, Textmarker, Buntstift und Tape.
- [x] Bar 3: fünf Werkzeugbuttons mit Popovers, Beispielstrichen, typabhängigen Controls und Reset; Strichstärken und Stricharten; sichtbarer Farb-Scroller mit Reordering und Plus.
- [x] Farbpaletten mit 21 Standardtönen und 11 Pastelltönen (Original-Screenshots auf Wunsch aus dem Repository entfernt), Presets/Angepasst/Pipette, Hinzufügen/Löschen/Sortieren/Reset und gesonderte Farben je Werkzeug.
- [x] Auswahlbar mit Farbwechsel für ausgewählte Inhalte, einschließlich mehrfarbiger Markierung.
- [x] Version/Playgrounds-App/Assets/Dokumentation/Prüfscripts auf V15 synchronisiert; statische, Geometrie-, Swift-Syntax- und Assetprüfungen bestanden; Commit und [PR #19](https://github.com/merta-studios/GoodNotes/pull/19) angelegt.
- [ ] Auf einem iPad mit Swift Playgrounds kompilieren und Finger-/Pencil-Pro-/Hover-/Haptik-/Dark-Mode-Verhalten testen; der lokale Linux-Test prüft weder UIKit-Typen noch Hardware.

Manuell offen: Swift-Playgrounds-/UIKit-Build auf einem iPad, Pencil-Pro-Rotation/Haptik, Hover, Lesbarkeit und Touch-Zonen in allen Dockpositionen sowie Dark Mode. Die statischen Tests sind kein Ersatz dafür.
