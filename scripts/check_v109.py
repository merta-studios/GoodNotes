"""V109 interaction, rendering, template, modal, and sidebar contracts.

Run from the repository root: python3 scripts/check_v109.py
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
src = root / "GoodNotesBetaV109.swiftpm" / "Sources"

def read(name: str) -> str:
    path = src / name
    assert path.is_file(), f"Missing source file: {path}"
    return path.read_text()

eraser = read("EraserControls.swift")
zoom_feat = read("ZoomViewFeature.swift")
multipage = read("MultiPageDocument.swift")
pk = read("PencilKitProjectionView.swift")
templates = read("PageTemplatesFeature.swift")
more_tpl = read("MoreTemplatesOverlayView.swift")
text_pop = read("TextPopoversViewController.swift")
sidebar = read("PagesSidebarView.swift")
notebook = read("NotebookView.swift")

# #1: Anchor-safe popover positioning (no half-height downward shift after pinAnimationToPointer)
assert "func setAnchorSafeFrame(_ targetFrame: CGRect)" in eraser
assert "func resetAnchorToCenter()" in eraser
assert "self.popover.setAnchorSafeFrame(target)" in notebook
assert "self.penBubble.setAnchorSafeFrame(target)" in notebook
assert "preparedPanel.setAnchorSafeFrame(" in notebook

# #2: Fast page switches + accurate passive stroke rendering (Fountain, Marker, Tape, Brush, Closed fragments)
assert "let fastBucket = min(bucket, 480)" in notebook
assert "stroke.isClosedFragment" in multipage
assert "TapeNib.sweptPath(" in multipage
assert "MarkerNib.sweptPath(" in multipage
assert "FountainNib.sweptPath(" in multipage
assert "BrushNib.sweptPath(" in multipage

# #3: Zoom View pan/pinch jump prevention & live stroke fidelity
assert "lastZoomPanTouchCount" in zoom_feat
assert "let clampedW = max(minW, min(maxW, old.width / relScale))" in notebook
assert "PassivePageRenderer.drawStroke(" in notebook

# #4: Pages never disappear on scroll/zoom (in-flight coalescing + populated tile mask + no 120Hz slot wipe)
assert "inFlightCompletions" in multipage
assert "visiblePopulatedTileRects" in pk
assert "if slot.pageIndex != idx {" in notebook
assert "slot.renderedRevision != rev || pxW >= slot.renderedBucketWidth" in notebook

# #5: Zoom-in stays anchored under 2 fingers without pushing the page upward
assert "zoomAnchorDocPoint" in notebook
assert "lastMultiTouchZoomOffset" in notebook
assert "if panRec.state == .began || panRec.state == .changed" in notebook

# #6 & #7: Hexagonal template, renames, borderless & line thickness options, dominant color & More Templates polish
assert "case hexagonal" in templates
assert 'case .twoColumn: return "Vokabelblatt"' in templates
assert 'case .millimeter: return "Millimeterpapier"' in templates
assert 'case .hexagonal: return "Hexagonalpapier"' in templates
assert "var borderless: Bool" in templates
assert "var lineWidthMultiplier: Double" in templates
assert "static func dominantColor(of image: UIImage)" in templates
assert "Ohne Rand" in more_tpl
assert "Dicke der Linien" in more_tpl
assert "Keine Einstellungen verfügbar." in more_tpl
assert "draggingPaperSource" in more_tpl

# #8: Deterministic Crayon seeds (no tile-rebake grain flicker)
assert "deterministicRandomSeed(for" in pk
assert "stableCreationDate" in pk

# #9, #10, #11: Rotate dismisses immediately + "Gedreht" toast, "Seite X" header, Settings modal window
assert 'showNotice("Gedreht")' in notebook
assert 'currentPageNumber: Int' in text_pop
assert 'Seite \\(currentPageNumber)' in text_pop
assert "final class SettingsModalOverlayView" in text_pop
assert "if let v = settingsModalOverlay, v.superview != nil { return v }" in notebook
assert "onOpenSettings" in text_pop and "presentSettingsModalOverlay()" in notebook

# #12: Pages sidebar overhaul (Alle Seiten, Darstellung Klein/Groß/Fenster modal, Auswählen multi-select,
# sharp shadowed cards with 4.5pt gapped green active border, centered open, In den Papierkorb + Undo/Redo)
assert "enum PagesDisplayMode" in sidebar
assert 'case .allPages: return "Alle Seiten"' in sidebar
assert "Darstellung" in sidebar
assert "Auswählen" in sidebar
assert "In den Papierkorb" in sidebar
assert "prepareForOpen(mostVisiblePageIndex" in sidebar
assert "isWindowPresentation" in sidebar
assert "if let v = pagesWindowOverlay, v.superview != nil { return v }" in notebook
assert "let deletedPage: NotebookPage?" in notebook
assert "handlePagesDisplayModeChange" in notebook

print("OK: GoodNotesBetaV109 passed all 12 V109 contract checks")
