# Auswahl-Icons aus Blattwerk (V28)

Quelle: [merta-studios/BlattwerkIcons/Beta](https://github.com/merta-studios/BlattwerkIcons/tree/main/Beta), Verzeichnis `Blattwerk-Beta.xcassets/`. Die Original-PNGs `@3x` wurden unverändert als jeweils gleichnamig zugeordnete `3x`-Imagesets in `GoodNotesBetaV30.swiftpm/Resources/ToolIcons.xcassets/` übernommen. Sie bleiben Beta-Assets; es wurde nichts in `Normal/` verschoben oder am Icon-Repository geändert.

| Aktuelle Aktion | Beta-Quelle | App-Imageset |
| --- | --- | --- |
| Größe ändern | `b01-groesse-aendern-gruen` | `B01Resize` |
| Ausschneiden | `b01-ausschneiden-gruen` | `B01Cut` |
| Duplizieren | `b01-duplizieren-gruen` | `B01Duplicate` |
| Löschen | `b01-loeschen-rot` | `B01Delete` |
| Kopieren | `b01-kopieren-gruen` | `B01Copy` |
| Einfügen | `b01-einfuegen-gruen` | `B01Paste` |
| Farbe ändern (nur im Menü) | `b01-farbe-aendern-gruen` | `B01Recolor` |
| Ebene nach vorne | `b02-ebene-nach-vorne-gruen` | `B02Front` |
| Ebene nach hinten | `b02-ebene-nach-hinten-gruen` | `B02Back` |
| Bildschirmfoto | `b04-bildschirmfoto-gruen` | `B04Screenshot` |

Die übrigen Beta-Motive (z. B. Bild zuschneiden und Umwandeln) haben gegenwärtig keine passende Lasso-Aktion und werden nicht vorzeitig eingesetzt. Im Auswahlbalken bleibt die tatsächliche Auswahlfarbe wie vor V27 als Farbscheibe mit Chevron sichtbar; nur im „…“-Menü trägt „Farbe ändern“ das Beta-Motiv. Das „…“-Symbol stammt aus dem bereits vorhandenen freigegebenen Normal-Asset `g02-mehr-gruen` (`BWMoreGreen`). Das native UIKit-Menü und die bestehenden Aktionen bleiben erhalten.
