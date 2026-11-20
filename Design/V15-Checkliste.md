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
- [x] Farbpaletten aus `IMG_0631.jpeg` (21 Töne) und `IMG_0632.jpeg` (11 Pastelltöne), Presets/Angepasst/Pipette, Hinzufügen/Löschen/Sortieren/Reset und gesonderte Farben je Werkzeug.
- [x] Auswahlbar mit Farbwechsel für ausgewählte Inhalte, einschließlich mehrfarbiger Markierung.
- [ ] Version/Playgrounds-App/Assets/Dokumentation/Prüfscripts auf V15 synchronisieren; statische, Geometrie-, Swift-Syntax- und Assetprüfungen; committen, PR, Merge; iPad-/Pencil-Test als ausstehend benennen.

Manuell offen: Swift-Playgrounds-/UIKit-Build auf einem iPad, Pencil-Pro-Rotation/Haptik, Hover, Lesbarkeit und Touch-Zonen in allen Dockpositionen sowie Dark Mode. Die statischen Tests sind kein Ersatz dafür.
