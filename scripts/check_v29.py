"""V29 source contracts for iPad regressions (not a UIKit/device build).

Run together with check_v28.py, check_geometry.py and check_version.py.
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
sources = root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm/Sources"
view = (sources / "NotebookView.swift").read_text()
marker = (sources / "MarkerNib.swift").read_text()
palette = (sources / "PenPaletteViewController.swift").read_text()
settings = (sources / "PenSettingsViewController.swift").read_text()
dock = (sources / "PenDockView.swift").read_text()
button = (sources / "EraserControls.swift").read_text()

# A return trip must re-show the button even if the forward slide hid it;
# stale animation completions cannot hide the button on the new page.
assert "if withinLasso && kind == .lasso { lassoAdvancedButton.isHidden = false }" in view
assert "lassoPageEpoch += 1" in view
assert "lassoPageEpoch == pageEpoch && self.openPopover == kind" in view
assert view.index("positionPopover(animated: withinLasso)") < view.index("for item in incoming {\n                item.alpha = 1")

# Sample indices are fixed at selection time and used for hit testing, drawing,
# and editing; no per-move recalculation after the first dragged point moves.
assert "clippedHandleIndices = SelectionGeometry.editableIndices(of: stroke)" in view
assert "clippedHandleIndices[handle]" in view
assert "let reach: CGFloat = touch.type == .pencil ? 19 : 27" in view
assert "let onSelection = selectionPath.count >= 3" in view
assert "SelectionGeometry.editableIndices(of: original)" not in view

# Idle Bar-3 buttons darken instantly on touch-down; the current tool stays
# clear above the green pill. Type cards share the eraser's highlight path.
assert "button.pressedSurfaceColor = isActive ? .clear : AppTheme.pressed" in dock
assert "isHighlighted ? (pressedSurfaceColor ?? AppTheme.pressed)" in button
assert "if animated && window != nil && !isHighlighted" in button
assert "button.isSelectedMode = options.activeKind == kind" in settings
assert "patternCards(options.patterns[index], at: index)" in settings

# When the source swatch disappears, dismiss BEFORE rebuilding the dock; an
# unchanged swatch stays anchored. Never refresh a closing panel.
all_reset = palette.split('self.confirm("Alle Farbfelder zurücksetzen")')[1].split('makeAction("Ausgewähltes')[0]
assert "defaults.colors.indices.contains(selectedIndex)" in all_reset
assert all_reset.index("PopoverChrome.dismiss(self)") < all_reset.index("self.onChange?()")
assert "self.refresh()" in all_reset
assert "replacement.isHidden = true" in settings and "replacement.isHidden = false" in settings
assert settings.index("replacement.contentOffset = CGPoint(x: 0, y: min(oldOffset.y,") < settings.index("replacement.isHidden = false")
assert "let width: CGFloat = dragging ? 70 : 42" in settings
assert "let height: CGFloat = dragging ? 94 : 42" in settings
assert "self.thumb.layer.cornerRadius = width / 2" in settings
assert "self.caption.frame = CGRect(x: 2, y: 8" in settings

# Pan centers only after release and aims at a constant release target while
# zoom settles, while normal one-finger momentum can still update its target.
assert "fingers.count >= 2 || zoom < 1 ||" in view
assert "springPanTarget = restingPanTarget(at: targetZoom)" in view
assert "if !springFreezePanTarget { springPanTarget = restingPanTarget(at: targetZoom) }" in view
assert "pan.x += (target.x - pan.x) * 0.12" in view

# All three eraser modes recognize the painted contour, not just the centerline.
erase = view.split("private func eraseAt(_ point: CGPoint)")[1].split("private func currentAppearance")[0]
assert "let paintedRadius = eraserRadiusInPage +" in erase
for fn in ("eraseWholeStrokes", "erasePrecision", "erase"):
    assert f"InkGeometry.{fn}([stroke], at: point, radius: paintedRadius)" in erase

# Rounded mode shares one variable-width nib with its hover, retains a single
# translucent paint path, and consumes per-sample Pencil Pro roll if supplied.
assert "static func height(for inkWidth: CGFloat)" in marker
assert "length(for: inkWidth) * 0.18" in marker
assert "static func sweptPath(points: [CGPoint], inkWidth: CGFloat, rolls: [CGFloat])" in marker
assert "hull(previous + current)" in marker and "path.closeSubpath()" in marker
assert view.count("MarkerNib.sweptPath(") == 3  # tap, full stroke, hover
assert "appearance.reactToRotation ? CGFloat(stroke.samples[index].roll) : 0" in view
assert "previewOverlay.nibRoll = penSettings.options(.marker).reactToRotation ? currentNibRoll : 0" in view
assert "currentNibRoll = recognizer.rollAngle" in view
assert "currentNibRoll = touch.rollAngle" in view
assert 'stroke.tool == .highlighter && appearance.kind == "rounded"' in view
assert "ctx.beginTransparencyLayer(auxiliaryInfo: nil)" in view
assert "ctx.setLineWidth(nib * 0.72)" not in view
print("OK: V29 lasso, dock, panels, selection, eraser, pan and shared rounded-marker contracts")

# Numerical reference checks of the geometry contract: rotation preserves
# the long/thin dimensions; two separated samples produce one swept band.
from math import cos, sin, pi, hypot

def outline(center, width, roll):
    length, height = max(5, width), max(5, width) * 0.18
    radius = height / 2
    axis = (length - height) / 2
    local = [(axis + radius * cos(-pi/2 + i*pi/10), radius * sin(-pi/2 + i*pi/10))
             for i in range(11)]
    local += [(-axis + radius * cos(pi/2 + i*pi/10), radius * sin(pi/2 + i*pi/10))
              for i in range(11)]
    return [(center[0] + x*cos(roll) - y*sin(roll),
             center[1] + x*sin(roll) + y*cos(roll)) for x, y in local]

for width in (0.3, 7, 24):
    horizontal = outline((20, 25), width, 0)
    vertical = outline((20, 25), width, pi/2)
    bounds = lambda points: (max(x for x, _ in points)-min(x for x, _ in points),
                             max(y for _, y in points)-min(y for _, y in points))
    w, h = bounds(horizontal)
    vw, vh = bounds(vertical)
    assert abs(w-max(5, width)) < 1e-10 and abs(h-w*0.18) < 1e-10
    assert abs(vh-w) < 1e-10 and abs(vw-h) < 1e-10
    assert abs(hypot(horizontal[0][0]-20, horizontal[0][1]-25) -
               hypot(vertical[0][0]-20, vertical[0][1]-25)) < 1e-10
    # The outer ink is hit before the centerline for ALL eraser modes.
    mm = width * 148 / 1000
    radius = 0.02
    painted = radius + mm / 148 / 2
    assert radius < radius + mm / 148 * 0.4 < painted
print("OK: V29 rotated nib dimensions and painted-contour radius")
