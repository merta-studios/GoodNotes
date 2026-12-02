# Eigene Scrollbewegung: Recherche und Integrationsrisiken

Stand: V141. Dies ist eine Recherche, keine implementierte oder auf dem iPad getestete Lösung.

## Verhalten und Quellen

- `UIScrollView.decelerationRate` beschreibt die Verzögerung nach dem Loslassen: https://developer.apple.com/documentation/uikit/uiscrollview/1619438-decelerationrate
- Ein Bericht im Apple-Entwicklerforum beschreibt, dass `scrollViewDidZoom` während der Zoom-Rückfederung keine laufenden Zwischenwerte liefert: https://developer.apple.com/forums/thread/658372. Das ist ein Erfahrungsbericht, keine garantierte Apple-Spezifikation.
- Eine veröffentlichte Näherung für den Widerstand beim Ziehen über eine Grenze ist `d * (c * x) / (d + c * x)` mit `c = 0.55`, Überzug `x` und Ansichtsgröße `d`: https://holko.pl/2014/07/06/inertia-bouncing-rubber-banding-uikit-dynamics/. Die genauen privaten UIKit-Parameter und deren Verhalten auf allen iOS-Versionen sind nicht öffentlich garantiert.
- Eine häufig verwendete Näherung für normale Verzögerung ist exponentiell: `v(t) = v0 * 0.998^(1000*t)` (Zeit in Sekunden), mit entsprechend integrierter Position. Geschwindigkeit und Position müssen beim Übergang in eine eigene Feder erhalten bleiben: https://medium.com/@esskeetit/scrolling-mechanics-of-uiscrollview-142adee1142c. 0.998 allein beweist keine exakte Übereinstimmung mit UIKit.

## Was tatsächlich ersetzt werden muss

V141 nutzt `FingerCanvasScrollView` nicht nur als Eingabeerkennung, sondern als Geometrie- und Zustandsquelle für viele Funktionen (`contentOffset`, `zoomScale`, Insets, `isDragging`, `isDecelerating`, `isZooming`, Zoom-/Scroll-Delegate). Im `NotebookView.swift` gibt es über 200 Verweise auf `fingerScrollView`. Ein isoliertes Einschalten der alten `canvasPinch`- oder Touch-Fallbacks ersetzt daher weder die Scroll-Geometrie noch die Besitz- und Seitenlogik vollständig.

Ein eigener Controller braucht einen einzigen pro Frame veröffentlichten Zustand aus Zoom und Dokumentursprung; Papier und sämtliche Verbraucher müssen denselben Zustand im selben Commit erhalten. Die Navigation darf keine konkurrierende native Rückfederung auslösen. Dazu müssen explizit unterstützt werden: Pan, Pinch mit festem Dokumentpunkt unter dem Schwerpunkt, nahtloser Wechsel von zwei Fingern zu einem, unterbrechbare Trägheit und Feder, Änderungen der Dokument- und Viewportgrenzen, Pencil-/Finger-Konflikte, Auswahl und mehrere Seiten. Neben Metal sind PencilKit, Lasso, Laser, Lineal, Texteditor, passive Seiten und Zoom-Übersicht betroffen.

## Erforderliche Prüfung

Neben deterministischen Physik- und Zustandsübergangstests sind ein tatsächlicher iOS-Build und ein iPad-/Pencil-Test nötig. Prüfen: beide Scrollachsen, alle Zoomgrenzen, gleichzeitiges Pan/Pinch, erneutes Greifen während Feder/Trägheit, Scrollen über Seitengrenzen, gemischte Seitengrößen, Seitenleiste/Rotation, Pencil-Zeichnen und Auswahl. Ein Linux-isim-Lauf beweist nicht die genaue Darstellung oder Apple-ähnliche Haptik; insbesondere hat er in V140 inkonsistente Presentation-Layer-Koordinaten geliefert. Das Ziel ist eine möglichst ähnliche Näherung, keine unbelegte Behauptung einer exakten Reproduktion privater UIKit-Physik.
