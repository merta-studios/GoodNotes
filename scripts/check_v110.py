"""V110 focus, rendering, zoom view, modal, crayon, toolbar, popover, and sidebar contracts.

Run from the repository root: python3 scripts/check_v110.py
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
src = root / "GoodNotesBetaV110.swiftpm" / "Sources"


def read(name: str) -> str:
    path = src / name
    assert path.is_file(), f"Missing source file: {path}"
    return path.read_text()


eraser = read("EraserControls.swift")
multipage = read("MultiPageDocument.swift")
pk = read("PencilKitProjectionView.swift")
templates = read("PageTemplatesFeature.swift")
more_tpl = read("MoreTemplatesOverlayView.swift")
text_pop = read("TextPopoversViewController.swift")
sidebar = read("PagesSidebarView.swift")
notebook = read("NotebookView.swift")
hc = read("HandwritingConvertOverlayView.swift")
crop = read("ImageCropOverlayView.swift")
shot = read("SelectionScreenshotViewController.swift")
create_obj = read("CreateObjectOverlayView.swift")

# #1: Proactive page focus on scroll, hover, drag/zoom end, tap
assert "let dominant = mostVisiblePageIndex()" in notebook
assert "activatePageIfNeeded(at: pencilPosition, suppressBridgeOverlay: false)" in notebook
assert "activateCenteredVisiblePageIfIdle()" in notebook

# #2: Instant drawing on previously unfocused pages without bridge obstruction
assert "suppressBridgeOverlay: Bool = false" in notebook
assert "activatePageIfNeeded(at: location, suppressBridgeOverlay: true)" in notebook
assert "inkLayerCount = page.strokes.count" in notebook
assert "func flushDirtyCommittedCanvasesIfNeeded()" in pk
assert "pencilKitProjection.flushDirtyCommittedCanvasesIfNeeded()" in notebook

# #3: Razor-sharp live CATiledLayer page templates on passive pages
assert "let templateView = PageTemplateBackgroundView(frame: .zero)" in multipage
assert "let inkOnly: Bool" in multipage
assert "includeTemplate: Bool = true" in multipage
assert "slot.templateView.template = template" in notebook
assert "inkOnly: true" in notebook
assert "tiled.levelsOfDetail = 6" in templates
assert "tiled.levelsOfDetailBias = 5" in templates

# #4a/b/c: Zoom View tap-to-center, minimal post-stroke overview scroll, O(1) lag-free writing
assert "ensureZoomBoxVisibleInOverview(animated: true)" in notebook
assert "private func ensureZoomBoxVisibleInOverview(animated: Bool)" in notebook
assert "let tappedPageIdx = pageIndex(atScreenPoint: location)" in notebook
assert ".appending(PKDrawing(strokes: appended[layer]))" in pk
assert "committedCanvasNeedsSync" in pk

# #5: Unified centered modals — opacity-only fade, no scale animation, no backdrop tap-to-dismiss
for label, src_text in [
    ("HandwritingConvertOverlayView", hc),
    ("ImageCropOverlayView", crop),
    ("SelectionScreenshotViewController", shot),
    ("CreateObjectOverlayView", create_obj),
    ("MoreTemplatesOverlayView", more_tpl),
    ("SettingsModalOverlayView", text_pop),
    ("pagesWindowOverlay", notebook),
]:
    assert "V110 (#5)" in src_text, f"Missing V110 (#5) modal unification in {label}"
assert "backdropTapped" not in crop
assert "pagesWindowBackdropTapped" not in notebook

# #6: More Templates constant gray hero, animated rows, expandable line thickness dropdown, dividers, higher/larger badge
assert "var arrowFlipped: Bool = false" in eraser
assert "let grayH: CGFloat = 382" in more_tpl
assert "lineThicknessRowButton" in more_tpl
assert "lineThicknessSliderContainer" in more_tpl
assert "settingsDivider5" in more_tpl
assert "let badgeSize: CGFloat = 32" in more_tpl

# #7: Native screen-viewport live Crayon + restored Apple Pencil pressure curve & wax pigment pass
assert "liveCrayonScreenBounds" in pk
assert "applyLiveCrayonDrawing(for:" in pk
assert "min(4.16, 0.20 + 3.96" in pk
assert "pressureCorePoints" in pk

# #8 & #9: Bar 2 scroll latch guarded to interactive scroll + Bar 3 haptics for Pencil Pro & Finger
assert "let bar2ActiveDrag = bar2ScrollView.isTracking || bar2ScrollView.isDragging || bar2ScrollView.isDecelerating" in notebook
assert "let userActivelyScrolling = scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating" in notebook
assert "selectionFeedback.selectionChanged(at: location)" in notebook

# #10 & #11: "✓  Gedreht" toast, dynamic compact "Seite drehen" shrink (240 pt), double-height "Seite X" preview header
assert 'showNotice("✓  Gedreht")' in notebook
assert "return min(maxAvailableHeight, 240)" in text_pop
assert "let pageHeaderH: CGFloat = rowH * 2" in text_pop
assert "pagePreviewImage: previewThumb" in notebook

# #12: Pages sidebar 2-column Large, darker translucent green pills, horizontal Seiten<->Gliederung slide,
# dark green active frame & page number, hover/press animations, animated Auswählen mode
assert "case .large: return 2" in sidebar
assert "sectionBodyClipContainer" in sidebar
assert "pagesBodyContainer" in sidebar
assert "outlineBodyContainer" in sidebar
assert "activeDarkGreen" in sidebar
assert "setMultiSelectMode(_ selecting: Bool, animated: Bool)" in sidebar
assert "let badgeSide: CGFloat = w < 100 ? 26 : 32" in sidebar

print("OK: V110 contracts verified (#1 through #12)")
