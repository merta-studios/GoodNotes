# Notizzettel – verbindliche Interaktionsregeln

Die folgenden Regeln beschreiben die vom Nutzer verlangte Semantik, nicht bloß die optische Farbleiste. Eine Teilimplementierung darf nicht als vollständige Zettel-Unterstützung ausgegeben werden. `VERSION`/Playgrounds-Projekt ist die ausführbare Umsetzung, dieses Dokument ist der Referenzvertrag für spätere Änderungen.

## Erstellen und Darstellen

- Das Notizzettel-Werkzeug zeigt auf dem Blatt keine Hover-Vorschau. Ein Pencil-Tap auf dem Blatt erstellt an dieser Position ein abgerundetes, ausgeklapptes Rechteck in der fest gewählten Bar-3-Farbe. Danach wird Lasso aktiviert und der neue Zettel direkt im Größenmodus ausgewählt. Das Werkzeug dient nur der Erstellung; Bearbeitung/Bewegung erfolgt über Lasso.
- Zettel besitzen eine eigene Ebene vor Tape. Ihre Reihenfolge innerhalb der Zettelebene ist veränderbar. Ein ausgeklappter Zettel kann beliebig breiter, höher, kleiner und größer gezogen werden; **niemals gedreht**.
- Ein eingeklappter Zettel ist ein kleines Zettel-Icon an der linken oberen Ecke seiner ausgeklappten Lage, mit derselben Farbe und fester Bildschirm-/Modellgröße. Inhalt bleibt erhalten, wird aber nicht angezeigt; weder Ein- noch Ausgliedern von Inhalt ist im eingeklappten Zustand möglich. Aufklappen stellt die vorige ausgeklappte Geometrie wieder her.

## Inhalt und Clipping

- Beginnt ein Strich *innerhalb* eines ausgeklappten Zettels, wird er diesem Zettel zugeordnet, falls er Fineliner, Füller, Pinsel, Buntstift oder Draw Shape ist. Tape, Laser, weitere Zettel und andere Werkzeuge sind nicht zuordenbar. Der Startpunkt entscheidet für den gesamten Strich; außerhalb begonnene Striche bleiben auf dem Papier, selbst wenn sie später über den Zettel laufen.
- Zugeordnete Striche bleiben samt Positionen außerhalb der Zettelgrenze erhalten, werden aber nur innerhalb der aktuellen Zettelgrenze angezeigt. Beim Einklappen werden sie verborgen. Sie werden beim Verschieben des Zettels mitbewegt. Die Papier-/Zettelzuordnung wird in der Sitzungsseite modelliert; bestehende Regel bleibt: kein Speichern der Seite über App-Neustarts hinweg.
- Beginnt ein Lasso *innerhalb* eines ausgeklappten Zettels und umfasst dessen Inhalt, wählt es **nur zugeordnete Inhalte**. Die Auswahlkontur/Anzeige ist an der Zettelgrenze geclippt. Beginnt das Lasso außerhalb oder umfasst es innen keinen Inhalt, wählt es Papierinhalte und den Zettel, nicht dessen interne Striche.
- Beim Ziehen ausschließlich ausgewählter Inhalte eines Zettels über dessen Grenze erscheint am Zettel ein dicker, leicht transparenter blauer Rand. Loslassen außerhalb gliedert den Inhalt auf das Papier aus. Wenn alle separat ausgewählten Striche kompatibel sind und ihr Zieh-Input innerhalb eines ausgeklappten Zettels landet, zeigt derselbe blaue Rand das Eingliedern an; beim Loslassen werden diese Striche zu Zettelinhalt. Ein eingeklappter Zettel ist nie Eingliederungsziel.
- Ist der Zettel selbst Teil einer Papierauswahl, bewegt er sich mit all seinen zugeordneten Inhalten, unabhängig davon, ob daneben weitere Papierobjekte gewählt sind.

## Auswahlmodi

- **Normal:** Jeder Input innerhalb des gestrichelten Auswahlbereichs kann die Auswahl halten/verschieben. Ein Input außerhalb entfernt sie sofort, außer auf der zugehörigen Auswahlbar oder in deren Fenster. Auch ein Kreis um einen tatsächlich getroffenen Strich muss wählbar sein.
- **Punkte verschieben:** Nur die tatsächlich getroffene Linie oder ein Punkt/Griff darf bewegt werden; anderer Papier-Input entfernt die Auswahl. Ausnahme: ein geschlossenes Objekt mit mindestens 10 % Fülldeckkraft ist auch innen greifbar. Ungefüllte Objekte sind innen nicht greifbar.
- **Größe ändern:** Der gesamte innere Rechteckbereich ist greifbar, Input außerhalb entfernt die Auswahl (Bar/Fenster ausgenommen). Mittlere Kantengriffe sind kleiner und ungefähr doppelt so lang wie hoch, deutlich anders als Eckgriffe.
- Die Auswahl gehört ausschließlich zum Lasso: Wechsel zu Text, Objekten, Bildern, Formen, Notizzettel oder Laser entfernt sie sofort.
- Tap auf einen ausgeklappten Zettel mit Finger oder mit Pencil im Lasso aktiviert direkt den Größenmodus. Kein Zettel ist drehbar.

## Ein- und Ausklappen

- Ist im Größenmodus **genau ein ausgeklappter Zettel** ausgewählt, bietet Auswahlbar und „…“-Menü **Einklappen** (Blattwerk Beta/B02 `b02-einklappen-gruen.png`); Aktion klappt ein und löscht die Auswahl.
- Ist im Normalmodus **genau ein eingeklappter Zettel** ausgewählt, bieten Bar und Menü **Ausklappen** (Blattwerk Beta/B02 `b02-ausklappen-gruen.png`); Aktion klappt aus und löscht die Auswahl.
- Ein einzelner eingeklappter Zettel bietet **keine** Aktion „Größe ändern“. Bei Gruppenauswahl mit anderen größenänderbaren Objekten bleibt die Aktion verfügbar, entfernt aber den eingeklappten Zettel beim Wechsel in den Größenmodus aus der Auswahl.
- Finger-Tap in jedem Werkzeug bzw. Pencil-Tap im Lasso auf einen eingeklappten Zettel klappt ihn alternativ aus. Ein- und Ausklappen beenden stets die Auswahl.

## Zuständigkeit und Tests

- Änderungen müssen mindestens die Trennung von Seiteninhalt und Zettelinhalt, Startpunkt-Zuordnung, Sicht-Clipping, Layering, Hitregionen aller drei Modi, Gruppentransformation, Ein-/Ausgliederung und Undo zusammen prüfen. Quelltext-Contracts und iOS-Typcheck ersetzen keinen iPad-/Pencil-Test.
