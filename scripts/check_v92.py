"""Static checks for GoodNotesBetaV92 changes and regressions.

Run from the repository root: python3 scripts/check_v92.py
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
version = int((root / "VERSION").read_text().strip())
assert version >= 92, f"Expected VERSION >= 92, got {version}"
pkg = root / f"GoodNotesBetaV{version}.swiftpm"
src = pkg / "Sources"

nb = (src / "NotebookView.swift").read_text()
proj = (src / "PencilKitProjectionView.swift").read_text()
stroke = (src / "Stroke.swift").read_text()
eraser = (src / "EraserControls.swift").read_text()
pen_pal = (src / "PenPaletteViewController.swift").read_text()
text_prefs = (src / "TextToolPreferences.swift").read_text()
text_dock = (src / "TextDockView.swift").read_text()
text_pop = (src / "TextPopoversViewController.swift").read_text()

# 1. Unified Layer 1 across Pen, Shapes (+ fills), Pencil, Tape, Unlocked Images, Sticky Notes (+ children), Text Boxes
assert "case shapeFill(ShapeFillEntry)" in proj
assert "case image(ImageTileEntry)" in proj
assert "case textBox(InkStroke, CGRect)" in proj
assert "case stickyNote(note: InkStroke, children: [InkStroke], bounds: CGRect)" in proj
assert "var snapshotTextBox:" in proj
assert "var snapshotStickyNoteGroup:" in proj
assert "snapshotTextBoxForLayer1" in nb
assert "snapshotStickyNoteGroupForLayer1" in nb
assert "currentHiddenProjectionStrokeIDs" in nb
assert "syncProjectionHiddenStrokeIDs" in nb
assert "tiledLayerSubset" in proj

# 2. Faster Eraser (all 3 modes: AABB/squared-distance rejection + Unified Hide-Once Live Overlay)
assert "sweepMinX" in stroke and "radiusSq" in stroke
assert "precisionEraserHiddenIDs.insert(original.id).inserted" in nb
assert "precisionEraserActiveLayers.insert(3)" in nb

# 3. Dark Mode fixes, fillSlider non-snapback, flicker-free Sticky Note detach & Text General Resize clamp
assert "fillLabel.textColor = AppTheme.ink" in pen_pal
assert "!fillSlider.isTracking" in pen_pal
assert "settleFillSlider" in pen_pal
assert "lassoChevron.tintColor = UIColor(white: 0.42, alpha: 1)" in nb
assert "laserChevron.tintColor = UIColor(white: 0.42, alpha: 1)" in nb
assert "lassoLiveSelectionTransform" in nb
assert "transformBefore.indices.contains(idx)" in nb

# 4. Squeeze Bar 25% closer, 2 placeholder buttons, inward upper-edge gradient shadow
assert "private final class RadialPlaceholderButton: UIControl" in eraser
assert "wand.and.stars" in eraser
assert "61.2 * 0.75" in eraser
assert "func updateHover(at point: CGPoint, active: Bool)" in eraser
assert "func resetButtonStates()" in eraser
assert "drawLinearGradient" in eraser
assert "squeezeRing.updateHover(" in nb
assert "squeezeRing.resetButtonStates()" in nb

# 5. Text Bar 3 transform-safe layout & TextDropdownPillButton
assert "private final class TextDropdownPillButton: AccessoryButton" in text_dock
assert "static let horizontalPreferredWidth: CGFloat = 498" in text_dock
assert "private func place(_ view: UIView, rect: CGRect)" in text_dock
assert "roundedRect: dotRect.insetBy" in text_dock

# 6. Text Popovers: GlassBackButton settings hidden from Selection Bar, stacked RoundedActionButton fonts,
#    IMG_0689 TextBoxStyle Segmented Control + 10 default presets + 15-slot drag reorder
assert "private func makeTextSettingsGlassButton() -> GlassBackButton" in text_pop
assert text_pop.count("var hideSettingsButton: Bool = false") >= 4
assert nb.count("vc.hideSettingsButton = true") >= 4
assert "UISegmentedControl(items: [\"Voreinstellungen\", \"Erweitert\"])" in text_pop
assert "handlePresetDrag" in text_pop
assert "static let maxBoxStylePresets = 15" in text_prefs
assert "areBoxStylesDefault" in text_prefs
assert "Alle Textfeldstile zurücksetzen" in text_pop

# 7. Text UX: tap text boxes inside Sticky Notes, Selection Bar live multi-color, 2-step tap-outside & Red Pin lifecycle
assert "selectedColorsForSelectionBar" in nb
assert "returnToTextToolWhenCleared" in nb
assert "returnToTextToolPreservingPin" in nb
assert "enterTextBoxEditOnCommit" in nb
assert "topTextIdx > topNoteIdx" in nb

print("OK: all V92 feature, unified layer, eraser, squeeze bar, dark mode, and text UX contracts passed")
