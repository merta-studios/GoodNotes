"""Static checks for GoodNotesBetaV91 changes and regressions.

Run from the repository root: python3 scripts/check_v91.py
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
version = int((root / "VERSION").read_text().strip())
assert version >= 91, f"Expected VERSION >= 91, got {version}"
pkg = root / f"GoodNotesBetaV{version}.swiftpm"
src = pkg / "Sources"

nb = (src / "NotebookView.swift").read_text()
grain = (src / "PencilGrain.swift").read_text()
eraser = (src / "EraserControls.swift").read_text()
img_grid = (src / "ImagePickerGridView.swift").read_text()
sticky = (src / "StickyNoteGeometry.swift").read_text()
sel_geo = (src / "SelectionGeometry.swift").read_text()
sel_ctrl = (src / "SelectionControls.swift").read_text()
pen_pal = (src / "PenPaletteViewController.swift").read_text()
lasso_picker = (src / "LassoColorPickerViewController.swift").read_text()
text_prefs = (src / "TextToolPreferences.swift").read_text()
text_dock = (src / "TextDockView.swift").read_text()
text_pop = (src / "TextPopoversViewController.swift").read_text()

# 1. Colored pencil tilt 90-degree fix
assert "let angle = azimuth + jitter" in grain
assert "azimuth + .pi / 2" not in grain

# 2. Squeeze Bar 100-degree span & thinner/brighter border
assert "let span: CGFloat = 100.0 * .pi / 180.0" in eraser
assert "ctx.setLineWidth(0.65)" in eraser

# 3. Sticky Note drag orphan children + text box attachment
assert "noteIDs.contains(pid)" in nb
assert "StickyNoteGeometry.canAttach" in nb
assert "!stroke.isNote && !stroke.isLocked" in sticky
assert "if stroke.isImage || stroke.isText" in sticky

# 4. Image Tool Settings redesigned 2-column square locked images grid
assert "Gesperrte Bilder" in img_grid
assert "LockedImageUnlockButton" in img_grid

# 5. Pen Bar slide-in from prepared tools
assert "let comingFromPrepared = oldPrepared != nil" in nb
assert "let penToPen = !comingFromPrepared" in nb

# 6. Speed-adaptive latency tuning
assert "liveStrokeSpeedPtPerSec" in nb
assert "(1.0 - 0.18 * speedFactor)" in nb

# 7. Text Bar 3 redesign (8 controls, no Favorites, PenSwatchButton, hover, direct pin)
assert "case favorites" not in text_dock
assert "PenSwatchButton" in text_dock
assert "func hover(at point: CGPoint, active: Bool)" in text_dock
assert "textDock.hover(" in nb
assert "if control == .pin" in nb
assert "isTextToolPinned.toggle()" in nb
assert "TextPinPopoverViewController" not in text_pop
assert "TextFavoritesPopoverViewController" not in text_pop

# 8. Text popovers redesign (zero-flicker, FontManager 3-6, compact sliders, centered LassoColorPicker, hideSettingsButton)
assert "animateTextPageTransition" in text_pop
assert "final class FontManagerViewController" in text_pop
assert "static let maxFonts = 6" in text_prefs
assert "hideSettingsButton" in pen_pal
assert "pal.hideSettingsButton = true" in nb
assert "allowsClearColor" in lasso_picker
assert "onClearColor" in lasso_picker
assert "Keine Farbe" in lasso_picker
assert "LassoColorPickerViewController(color:" in text_pop

# 9. Text creation, .textEdit Selection Bar, NotebookTextView suppressing Apple menus, anchored height, 1:1 min width, single-box resize, no point-edit, visual bounds, min/max resize
assert "private final class NotebookTextView: UITextView" in nb
assert "editMenuForTextIn range: NSRange" in nb
assert "select(.lasso, keepActiveTextEdit: true)" in nb
assert "shouldAnchorTextBoxBottom" in nb
assert "minimumSquareWidthRef" in text_prefs and "minimumSquareWidthRef" in nb
assert "visualBoundsNormalized" in text_prefs and "visualTextBounds: true" in nb
assert "!stroke.isNote, !stroke.isImage, !stroke.isText" in nb
assert "!stroke.isNote && !stroke.isImage && !stroke.isText" in nb
assert "freeFracU" in nb and "freeFracV" in nb

# 10. Zoom bounce-back sync & 2-finger zoom inside Lasso
assert "settlingFingerScrollInsets" in nb
assert "!fingerScrollView.isZoomBouncing" in nb
assert "activeDirectCount < 2" in nb
assert "fingerScrollView.zoomScale = targetZoom" in nb

# 11. Selection Bar enlarged icons & `…` menu includes all 6 Text actions
assert "CGSize(width: 27, height: 27)" in sel_ctrl
for action in [".textFontFamily", ".textFontSize", ".textFormat", ".textAlignment", ".textLineSpacing", ".textBoxStyle"]:
    assert f"MenuEntry(action: {action}" in nb

print("OK: all V91 feature, UI, geometry, and regression contracts passed")
