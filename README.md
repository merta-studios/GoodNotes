# GoodNotes – erster Swift-Playgrounds-Prototyp

## Auf dem iPad starten

1. Dieses Repository in **Working Copy** laden und den gesamten Repository-Ordner in **Dateien** verfügbar machen (z. B. „In Dateien sichern“). Den Inhalt von `GoodNotes.swiftpm` dabei nicht auseinanderziehen.
2. In **Swift Playgrounds** „App öffnen“/„Öffnen“ wählen, in **Dateien** zum Repository navigieren und **`GoodNotes.swiftpm`** antippen. Nicht `Package.swift` und nicht die `.goodnotes`-Datei öffnen.
3. Sobald das Projekt geladen ist, oben auf **„Starten“** tippen. Falls iPadOS nach einer Entwickleridentität/signierenden Team-ID fragt, das eigene Apple-Konto in Swift Playgrounds auswählen.

Benötigt ein iPad mit aktuellem Swift Playgrounds und iPadOS 17 oder neuer. Apple-Pencil-Hover benötigt ein dazu kompatibles iPad und einen kompatiblen Pencil; für die schräglageabhängige Schatten-Projektion wird ein Pencil mit Rollwinkeldaten benötigt.

## Was diese erste Version kann

- Dunkle obere grüne Bar (absichtlich leer) und hellere untere Bar mit genau zwei selbst gezeichneten Werkzeug-Icons; aktives Werkzeug auf abgerundeter weißer Fläche.
- Weißes A5-Blatt (148:210), Schatten, heller Hintergrund bzw. fast schwarzer Hintergrund im iPad-Dunkelmodus.
- Ein Finger verschiebt, zwei Finger zoomen gleichzeitig um ihren Berührungspunkt und verschieben. Nach Loslassen federt eine vollständig sichtbare Seite zurück in die Mitte; bei starkem Zoom darf der Blattrand bis zur Bildschirmmitte geschoben werden.
- Nur Apple Pencil erzeugt Striche. Fineliner schreibt mit festem Stil; Radiergummi entfernt berührte Abschnitte. Kein PencilKit.
- Pencil-Hover blendet einen Punkt auf dem Blatt ein/aus. Über der gesamten App kann ein Pencil-Pro-Schlagschatten erscheinen, nachdem tatsächlich Rollwinkeldaten beobachtet wurden; seine Richtung/Länge folgen Azimut und Neigung. Der Winkelwert `0` kann auch auf anderen Stiften auftreten, daher ist eine eindeutige Pro-Erkennung **ohne vorher beobachtete Rollbewegung** über die öffentliche API nicht möglich.

**Bewusste Grenzen:** Kein Speicher-/Ladesystem: Striche verschwinden beim Beenden. Keine Einstellung für Farbe oder Dicke. iPadOS stellt keine öffentliche API bereit, um die Haptik im Apple Pencil Pro gezielt bei einem eigenen Werkzeugwechsel anzusteuern; stattdessen wird das systemseitige Auswahlfeedback angefordert (auf iPads ggf. ohne spürbaren Effekt). Die App ist in dieser Linux-Umgebung nicht mit einem iOS-SDK ausführbar; bitte den ersten tatsächlichen Build in Swift Playgrounds auf dem iPad prüfen.

## Beispieldatei und Datenmodell

`SpeicherBeispiel.goodnotes` ist ein ZIP-Archiv mit GoodNotes-eigenen Protobuf-Indizes/Notizen und einer A5-PDF-Vorlage (`/MediaBox [0 0 419.53 595.28]`). Unser noch **nicht gespeichertes** Modell in `Sources/Stroke.swift` hat eine A5-Seite mit geordneten Strichen (`UUID`, Werkzeug) und pro Strich Samples (normalisierte Blattkoordinaten, Zeit, Druck, Azimut, Neigung). Das bildet die Idee der vorhandenen Strichdaten nach, ist aber weder das GoodNotes-Format noch ein GoodNotes-Importer. Persistenz ist ausdrücklich eine spätere Ausbaustufe.

Projektregeln stehen in [AGENTS.md](AGENTS.md), Icon-Quellen in `Design/`, fertige App-Ressourcen in `GoodNotes.swiftpm/Resources/`.
