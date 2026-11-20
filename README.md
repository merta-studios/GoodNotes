# GoodNotesBetaV1 – Swift-Playgrounds-App im Repository GoodNotes

## Auf dem iPad starten

1. Dieses Repository in **Working Copy** laden und den gesamten Repository-Ordner in **Dateien** verfügbar machen (z. B. „In Dateien sichern“). Den Inhalt von `GoodNotesBetaV1.swiftpm` dabei nicht auseinanderziehen.
2. In **Swift Playgrounds** „App öffnen“/„Öffnen“ wählen, in **Dateien** zum Repository navigieren und **`GoodNotesBetaV1.swiftpm`** antippen. Nicht `Package.swift` und nicht die `.goodnotes`-Datei öffnen.
3. Sobald das Projekt geladen ist, oben auf **„Starten“** tippen. Falls iPadOS nach einer Entwickleridentität/signierenden Team-ID fragt, das eigene Apple-Konto in Swift Playgrounds auswählen.

Benötigt ein iPad mit aktuellem Swift Playgrounds und iPadOS 17 oder neuer. Apple-Pencil-Hover benötigt ein dazu kompatibles iPad und einen kompatiblen Pencil; für die schräglageabhängige Schatten-Projektion wird ein Pencil mit Rollwinkeldaten benötigt.

## Was diese erste Version kann

- Zwei schmale grüne Bars (oben absichtlich leer) mit weichen, flachen unteren Ecken; darunter eine schwebende, derzeit **leere** weiße Leiste mit grauem Rand, 30:1-Seitenverhältnis und 75 % der Bildschirmbreite. In der zweiten grünen Bar genau zwei selbst gezeichnete Werkzeug-Icons; aktives Werkzeug auf kleiner abgerundeter weißer Fläche.
- Weißes A5-Blatt (148:210), Schatten, heller Hintergrund bzw. fast schwarzer Hintergrund im iPad-Dunkelmodus.
- Ein Finger verschiebt, zwei Finger zoomen gleichzeitig um ihren Berührungspunkt und verschieben. Während der Berührung bremst ein Gummiband am Verschiebelimit **und beim Versuch, unter 100 % herauszuzoomen**, zieht das Blatt aber noch nicht zurück. Erst nach dem Loslassen federt die Seite auf mindestens 100 % und – wenn vollständig sichtbar – zurück in die Mitte. Sobald eine Kante der Seite nicht mehr ganz in den sichtbaren Bereich passt, darf jede Kante bis zur Mitte geschoben werden.
- Nur Apple Pencil erzeugt Striche. Fineliner schreibt mit adaptiv stabilisierten Messpunkten, zwei sanften Glättungsdurchgängen und Vektor-Kurven; Radiergummi entfernt berührte Abschnitte. Kein PencilKit.
- Pencil-Hover zeigt **nur auf dem Papier** beim Fineliner einen tintengrößengetreuen Punkt und beim Radiergummi einen zoomabhängigen grauen Kreis; beim Radieren ist er leicht gefüllt. Die Werkzeugfelder verkleinern sich beim Drücken und zeigen einen animierten dunklen, transparenten Rahmen **hinter** der weißen Auswahl. Erst nach erfolgreichem Loslassen im Werkzeug wandert die weiße Auswahl; bei Abbruch bleibt sie stehen.
- Über der gesamten App kann ein Pencil-Pro-Schlagschatten erscheinen, nachdem tatsächlich Rollwinkeldaten beobachtet wurden; beim Schreiben/Radieren folgt er der Touch-Pose weiter. Seine Richtung/Länge folgen Azimut und Neigung. Der Winkelwert `0` kann auch auf anderen Stiften auftreten, daher ist eine eindeutige Pro-Erkennung **ohne vorher beobachtete Rollbewegung** über die öffentliche API nicht möglich.
- Ein Doppeltipp auf Apple Pencil Pro oder 2. Generation schaltet zwischen Radierer und dem zuletzt benutzten Zeichenwerkzeug (derzeit Fineliner) um. Über `UIPencilInteraction` wird die Systemeinstellung „Doppeltipp aus“ respektiert. Ein Wechsel während eines Strichs wird erst nach dem Abheben vollzogen, damit der Strich nicht mit dem anderen Werkzeug fortgesetzt wird.
- Beim Werkzeugwechsel mit dem Pencil meldet die App das sichtbare Einrasten der Werkzeugauswahl über den ansichtsgebundenen [`UICanvasFeedbackGenerator`](https://developer.apple.com/documentation/uikit/uicanvasfeedbackgenerator) (iPadOS 17.5+); für den Finger wird ansichtsgebundenes Auswahlfeedback angefordert. [Apple entscheidet](https://developer.apple.com/documentation/applepencil/playing-haptic-feedback-in-your-app), ob Haptik am Pencil Pro tatsächlich abgespielt wird (kompatible Hardware, aktivierte System-Haptik, App im Vordergrund). Ein eigener Haptikmotor wird nicht direkt angesteuert; insbesondere kann Hover allein kein garantiertes Ticken auslösen.

**Bewusste Grenzen:** Kein Speicher-/Ladesystem: Striche verschwinden beim Beenden. Keine Einstellung für Farbe oder Dicke. In dieser Linux-Umgebung ist kein iOS-SDK vorhanden; den tatsächlichen Build und die Pencil-Pro-Haptik bitte in Swift Playgrounds auf dem iPad testen.

## Beispieldatei und Datenmodell

`SpeicherBeispiel.goodnotes` ist ein ZIP-Archiv mit GoodNotes-eigenen Protobuf-Indizes/Notizen und einer A5-PDF-Vorlage (`/MediaBox [0 0 419.53 595.28]`). Unser noch **nicht gespeichertes** Modell in `Sources/Stroke.swift` hat eine A5-Seite mit geordneten Strichen (`UUID`, Werkzeug) und pro Strich Samples (normalisierte Blattkoordinaten, Zeit, Druck, Azimut, Neigung). Das bildet die Idee der vorhandenen Strichdaten nach, ist aber weder das GoodNotes-Format noch ein GoodNotes-Importer. Persistenz ist ausdrücklich eine spätere Ausbaustufe.

Die Ganzzahl der aktuellen Version steht in [`VERSION`](VERSION), die dazugehörige PR-Historie in [`VERSIONS.md`](VERSIONS.md). Vor der Freigabe prüft `python3 scripts/check_version.py` Projektnamen, Versionsnummer und Assets. Änderungen werden nach Prüfung automatisch als PR eröffnet und gemergt; auch ältere Versionen können über den jeweiligen PR-Merge-Commit wiederhergestellt werden. Projektregeln stehen in [AGENTS.md](AGENTS.md), Icon-Quellen in `Design/`, fertige App-Ressourcen in `GoodNotesBetaV1.swiftpm/Resources/`.
