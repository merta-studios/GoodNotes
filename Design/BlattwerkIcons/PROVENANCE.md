# Blattwerk-Icons für GoodNotesBetaV21

Vom Nutzer zur Integration bereitgestelltes Repository: https://github.com/merta-studios/BlattwerkIcons, Stand `7731d693048ad7f8c81255b1499453cda637b385`.

Die App enthält 47 unveränderte transparente 256×256-PNGs aus `AllIcons/256/` als `BW*.imageset` im Asset-Katalog. `generate.py` und `STILGUIDE.md` sind die Originalquellen der Vektorgeometrie. Die 47 SVGs in diesem Ordner wurden aus der im Skript definierten Geometrie/Palette und derselben Luminanzmaske für Monochrom-Varianten abgeleitet. Die Benennung `BW...Color/Black/White/Green` ordnet die App-Namen den Originalvarianten `farbe/schwarz/weiss/gruen` zu.

Die Schwarz-/Weiß-Masken enthalten dieselbe Alphageometrie; keine Icons werden zur Laufzeit generiert. Das bereits vorhandene Teilen-Icon bleibt bestehen, weil die Vorlage kein entsprechendes Motiv enthält.

V35: `BWDrawShapeColor/Black/White.png` sind unveränderte `@3x`-PNGs aus `Normal/Blattwerk.xcassets/g04-formen-werkzeug-{farbe,schwarz,weiss}.imageset/` von https://github.com/merta-studios/BlattwerkIcons (abgerufen 2026-11-20); sie ersetzen die lokal abgeleitete V21-Variante im App-Asset, ohne Änderungen am Icon-Repository. Das unbenutzte alte `DrawShape.imageset` wurde aus dem App-Katalog entfernt.

V36: Korrektur auf ausdrücklichen Nutzerhinweis. Das Draw-Shape-Werkzeug verwendet jetzt **G01 Formen**, nicht G04 Formen-Werkzeug: unveränderte 256-PNGs `Normal/PNG/256/G01/g01-formen-{farbe,schwarz,weiss}.png` aus https://github.com/merta-studios/BlattwerkIcons, jeweils direkt in `BWDrawShape{Color,Black,White}.imageset/` eingebunden. Die ursprüngliche V35-G04-Zuordnung war nicht das vom Nutzer gewünschte Motiv; das Icon-Repository wurde nicht verändert.
