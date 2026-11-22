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

- Ist im Größenmodus **genau ein ausgeklappter Zettel** ausgewählt, bietet Auswahlbar und „…“-Menü **Einklappen** (Blattwerk Beta/B02 `b02-einklappen-pfeile-gruen.png`); Aktion klappt ein und löscht die Auswahl.
- Ist im Normalmodus **genau ein eingeklappter Zettel** ausgewählt, bieten Bar und Menü **Ausklappen** (Blattwerk Beta/B02 `b02-ausklappen-pfeile-gruen.png`); Aktion klappt aus und löscht die Auswahl.
- Ein einzelner eingeklappter Zettel bietet **keine** Aktion „Größe ändern“. Bei Gruppenauswahl mit anderen größenänderbaren Objekten bleibt die Aktion verfügbar, entfernt aber den eingeklappten Zettel beim Wechsel in den Größenmodus aus der Auswahl.
- Finger-Tap in jedem Werkzeug bzw. Pencil-Tap im Lasso auf einen eingeklappten Zettel klappt ihn alternativ aus. Ein- und Ausklappen beenden stets die Auswahl.

## Zuständigkeit und Tests

- Änderungen müssen mindestens die Trennung von Seiteninhalt und Zettelinhalt, Startpunkt-Zuordnung, Sicht-Clipping, Layering, Hitregionen aller drei Modi, Gruppentransformation, Ein-/Ausgliederung und Undo zusammen prüfen. Quelltext-Contracts und iOS-Typcheck ersetzen keinen iPad-/Pencil-Test.

## V45-Nachschärfungen (Gerätefeedback)

- Erstgröße ca. 220 × 150 **Bildschirmpunkte zum Zeitpunkt des Erstellens**, auf die aktuelle Papierkoordinate umgerechnet; der Tap ist Mittelpunkt (am Papierrand begrenzen). Die eingeklappte Fläche ist halb so breit und halb so hoch wie der frühere Entwurf.
- Ein- und Ausklappen zeichnen eine kleine umgelegte, leicht dunklere untere rechte Ecke; eingeklappt zusätzlich dickerer abgerundeter Rand.
- Interne Inhalte dürfen nicht von der Blattgröße skaliert werden. Beim Verschieben/Größenändern folgt ihre Position nur der Verschiebung der **oberen linken Blattecke**. Beim Ziehen aus dem Zettel wird der Inhalt oberhalb der anderen Zettel gezeigt; erst nach dem Loslassen ändert sich seine Zuordnung.
- Ein Lasso, dessen Kontur die Blattgrenze überschreitet, wählt Papier und Zettel, nicht interne Inhalte. Nur vollständig innen begonnene/geführte Konturen dürfen interne Inhalte wählen. Im normalen Modus ist Einklappen auch bei genau einem ausgeklappten Zettel möglich.
- Bei ausschließlich ausgewählten Zetteln ist die Farbauswahl auf die zehn festen Bar-3-Farben beschränkt; in gemischter Auswahl ändert Umfärben nur Nicht-Zettel.

**Testbedarf:** V45-Quellcode und iOS-SDK-Typprüfung sind kein Nachweis für Verhalten auf iPad/Pencil; alle obigen Gesten inklusive Fenster-/Hover-Rückkehr, Drag-Transfer und Undo am Gerät prüfen.

## V46 – präzisierte Auswahl und Darstellung

- Der Lasso-Filter „Notizzettel“ steuert, ob die Zettel selbst per Lasso wählbar sind; es gibt keinen analogen Radiererfilter und das Zettelobjekt ist niemals radierbar. Eine Radiergeste ist ab ihrem Start bis zum Ende entweder an genau einen Zettel oder an die Papierregion außerhalb aller Zettel gebunden.
- Nach einer abgewählten internen Auswahl darf ein Tap auf äußere Schrift keine unsichtbare interne Auswahl mit Bar hinterlassen. Der Tap auf einen anderen Zettel wählt diesen regulär im Größenmodus. Eine neue Lasso-Geste außerhalb der aktiven Auswahl beginnt unmittelbar beim gleichen Pencil-Down.
- Eine normale Gruppenauswahl mit genau einem Zettel kann diesen ein- bzw. ausklappen; die Aktion hebt danach die Auswahl auf. Mehrere Zettel gleichzeitig bieten die Aktion nicht an.
- Falt- und Eckrundung bleiben bei einer Größenänderung konstant (nur bei sehr kleinen Rechtecken geometrisch begrenzt). Offene und geschlossene Ecken bekommen keine weiße Lücke: die dunklere Falte bedeckt den ausgeschnittenen Bereich, mit leicht verstärktem Schatten.
- Die Auswahl-Farbpalette zeigt ausschließlich die zehn unveränderlichen Zettelfarben; nur die Darstellung der Swatches ist leicht vertieft. Hover verstärkt den Rand, ohne die Farbe grau zu überdecken; ausgewählte Farbe(n) sind markiert.

**V46-Prüfgrenze:** lokale Contracts und Swift-Typprüfung prüfen keine Bedienung mit Pencil am iPad. Fenster-Hit-Tests, Zettel/Ink-Hitregionen, Radierregion, Palette und Lasso-Drag sind am Gerät separat nachzuprüfen.

## V47 – Gerätefeedback

- Pencil-Lasso innerhalb eines offenen Zettels kann internen Inhalt umkreisen/verschieben; erst ein leerer Tap wählt das Blatt. Sehr kleine Umkreisungen verhalten sich wie ein Tap auf ihre Mitte.
- Beim Verschieben auf einen Zettel wird die Vorschau sofort an dessen Rand geclippt. Beim Herausziehen wird sie hinter den Zetteln angezeigt; beim Loslassen auf Papier ist die Elternreferenz entfernt. Radieren ist auf die am Start bestimmte Region beschränkt, einschließlich der Radierfläche am Blattrand.
- Die Knick- und Eckradien sind in Bezug auf die Papiergröße definiert, nicht in der aktuellen Bildschirm-/Zoomgröße. Die Falte bleibt bei beiden Zuständen erkennbar. Ein- und Ausklappen nutzen die vom Nutzer vorgegebenen Pfeil-Icons aus `merta-studios/BlattwerkIcons`, Beta/PNG/256/B02.
- Ein einzelner Zettel innerhalb einer normalen Mehrfachauswahl kann ein-/ausgeklappt werden; danach wird die gesamte Auswahl entfernt.

**Noch offen für den Gerätetest:** Die statischen Vertragsprüfungen belegen nicht, dass Touch-Weitergabe, Gesten, Resize und Layer-Reihenfolge im iPad-Renderer richtig sind.

## V48 – Geräte-Nachbesserungen (weiterhin zu testen)

- Frühere V48-Regel (durch V50-Gerätefeedback ersetzt): Direkte Taps auf zugeordnete Handschrift wählten diese einzeln aus. Ab V50 gilt stattdessen: freie Handschrift wird per Tap nicht einzeln ausgewählt; geometrische Formen bleiben tappbar. Eine neue Formauswahl zeigt nur ihre eigene Kontur.
- Das Ziehen der Auswahl per Pencil Pro darf beim Drehen und an Resize-Griffen das Überführen zu einem anderen ausgeklappten Zettel beziehungsweise zurück aufs Papier nicht abschalten. Inhalte des Zettels skalieren beim Resize des Zettels weiterhin nicht.
- Die Rundungen und der Knick sind kleiner; die Ecke zeigt nur ein dunkleres Dreieck, keine helle zweite Fläche. Im eingeklappten Zustand folgt die Kontur der Diagonale statt über das Dreieck zu laufen.
- Der Radierer bleibt an die beim Beginn bestimmte Region gebunden, darf am Rand des Zettels aber nicht auf einen wirkungslosen Radius schrumpfen; den Zettel selbst radiert er nie.

**Geräteprüfung erforderlich:** Hit-Priorität, Pencil-Pro-Drehung, Papiergrenzen, Strich-Clipping, Radiermodus und Rückgängig an einem iPad nachstellen.

## V49 – Geräte-Nachbesserung (iPad-Test ausstehend)

- Radieren bleibt an die Startregion gebunden, läuft aber beim Überfahren einer Zettelgrenze weiter: außerhalb gestartete Gesten bearbeiten weiterhin Papierinhalt, innerhalb gestartete weiterhin nur zugeordnete Zettelstriche. Aus dem Radierer entstandene Fragmente erben die Eltern-ID des Zettels.
- Direkter Pencil- oder Finger-Tap auf zugeordnete Handschrift priorisiert den tatsächlich getroffenen Strich gegenüber der Zettelfläche, auch wenn bereits ein anderer Zettel ausgewählt ist. Winzige Striche bekommen eine sichtbare Auswahlkontur.
- Die offene Fläche hat keinen ausgeschnittenen papierhellen zweiten Knick mehr: ein dunkleres Dreieck liegt auf dem durchgehenden Blatt. Die geschlossene Außenkontur läuft um die Ecke statt diagonal durch das Dreieck.

Der tatsächliche iPad-/Pencil-Test bleibt erforderlich; Quelltextprüfungen können den Bericht des Nutzers nicht widerlegen.

## V50 – Tap, Größenmodus und Falte (Gerätebefund)

- Freie Handschrift **im Zettel** wird durch Tap niemals einzeln ausgewählt, auch nicht als normale gerade Linie. Nur geometrisch erkannte Objekte sind per Tap einzeln wählbar; ihre Lasso-Umkreisung bleibt davon unabhängig.
- Finger-Tap und Pencil-Lasso-Tap auf einen offenen Zettel wählen das Blatt unmittelbar im Modus „Größe ändern“, auch nach einer anderen Auswahl. Interne Handschrift verdeckt dabei den Zettel-Tap nicht.
- Offen bleibt am unteren rechten Eck nur die dunkle Falte. Eingeklappt liegt das dunkle Dreieck nach innen; die dickere Umrandung darf nicht über das Dreieck gezogen werden.

**Validierung:** Quelltext-Contracts und iOS-SDK-Typcheck sind kein Gerätetest. Mit Pencil/Finger auf dem iPad prüfen.

## V51 – Punktmodus und Faltenform (historische Vorgabe, teilweise durch V52 ersetzt)

Dieser Abschnitt ersetzt die widersprechenden früheren Faltenregeln für die Darstellung und präzisiert den Punkte-Modus; die V50-Tap-Regel für freie Handschrift bleibt bestehen.

- Eine im Zettel zugeordnete geometrische Form lässt sich im Modus „Punkte verschieben“ direkt an ihrer tatsächlich getroffenen Linie als ganze Form bewegen.
- Wird ein Punkt/Anker einer solchen Form gezogen, bleibt er innerhalb des Zettelrechtecks; die Form behält ihre Zettelzuordnung und darf durch diesen Griff nicht auf das Papier ausgegliedert werden.
- Die Falte folgt der Skizze: genau das dunkle Dreieck mit den Eckpunkten oben links, oben rechts und unten links innerhalb des kleinen Faltquadrats. Beim offenen Zettel wird das helle komplementäre Dreieck entfernt; keine zweite helle Dreiecksfläche und keine Abrundung der Faltdiagonale.
- Beim eingeklappten Zettel wird die kräftige Umrandung an der Falte ausgespart und nicht über das dunkle Faltdreieck gezeichnet. Die Faltdiagonale bleibt gerade und scharf; keine Rundung als Ersatz.

**Validierung:** Diese Regeln müssen mit Formlinie/Anker und Zettelfalte auf dem iPad geprüft werden. Quelltext-Contracts und iOS-SDK-Typcheck sind kein Ersatz für den Pencil-/Gerätetest.

## V52 – Punkte außerhalb des Zettels und durchgehende Ecke

Dieser Abschnitt ersetzt ausschließlich die V51-Begrenzung von Formankern und die unerwünschte inverse Ecke. Alle übrigen Zettelregeln gelten weiter, insbesondere Zuordnung, Clipping, Faltdreieck, Falzgröße und Falzschatten.

- Im Modus „Punkte verschieben“ zieht Berühren der tatsächlich getroffenen Linie eine zugeordnete geometrische Form als Ganzes. Ein gezogener Anker darf beliebig über den Zettelrand hinausgehen; die Form behält jederzeit ihre `noteParent`-Zuordnung, wird am Zettel geclippt und beim Loslassen **nicht** auf das Papier ausgegliedert.
- Die untere rechte Blattfläche bleibt sowohl im offenen als auch im eingeklappten Zustand durchgehend. Keine inverse, ausgesparte oder rechteckig maskierte Zweitecke am Falz. Das vorgesehene dunkle Dreieck in unveränderter Orientierung samt weichem Schatten bleibt als Overlay erhalten.
- Quelltext-Contracts, geometrische Prüfungen und iOS-Typcheck ersetzen nicht den manuellen iPad-/Pencil-Test der Formlinie, frei beweglichen Anker, Clipping-/Zuordnung sowie offenen und eingeklappten Falte.
