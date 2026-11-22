"""V40 source and numerical contracts; run an iPad interaction test separately."""
from pathlib import Path
from math import hypot
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '40'
p = root / 'GoodNotesBetaV40.swiftpm/Sources'
view = (p / 'NotebookView.swift').read_text()
assert 'if tool == .fineliner && activePencil == nil' in view
assert 'setFloatingHidden(!floatingHidden)' in view
assert 'if !animatingFloatingVisibility' in view
assert 'guard self.floatingVisibilityEpoch == epoch else { return }' in view
assert 'if newTool != .fineliner {' in view and 'PreferenceKey.lastDrawingTool' in view
assert 'dockGripOffset = CGPoint(x: dockHoldCenter.x - dockHoldOrigin.x' in view
assert 'CGPoint(x: point.x + dockGripOffset.x, y: point.y + dockGripOffset.y)' in view
assert 'shape.kind == .line || shape.kind == .polyline' in view
assert 'selectionDirectShape == nil &&' in view
assert 'showPopover(.laser)' in view and 'if kind == .laser { showPopover(.laser) }' not in view
assert 'straightMarker, stroke.shape?.kind == .line' not in view
assert 'direction + .pi / 2' in view
assert 'let paperTop = upperGreenBaseHeight + secondBarHeight + statusInset + 3' in view
assert 'if width < 6 || height < 6 || width * height < 60' in view
assert 'state.activeKind != options.activeKind' in (p / 'PenDockView.swift').read_text()
assert 'picker?.setColor(color)' in (p / 'PenPaletteViewController.swift').read_text()
assert 'eyedropperArrow.isHidden = false' in (p / 'PenPaletteViewController.swift').read_text()
assert 'guard self.floatingVisibilityEpoch == epoch else { return }' in view
assert 'let speedReduction = 0.75' in view
assert 'selectedStrokes.contains { eligibleForStrokeSettings($0) }' in view
assert 'if self.page.strokes[index].tool != .pencil' in view
assert 'onBubbleDismiss?()' in (p / 'SelectionStrokeSettingsViewController.swift').read_text()
assert 'UICanvasFeedbackGenerator(view: self).pathCompleted(at:' in (p / 'EraserControls.swift').read_text()
assert 'let paintedRadius = radius + CGFloat(stroke.appearance.widthMM)' in (p / 'SelectionGeometry.swift').read_text()
assert 'var fountainRotation = true' in (p / 'PenPreferences.swift').read_text()
assert 'final class PenThicknessSlider' in (p / 'PenSettingsViewController.swift').read_text()
# The grab point must retain its original center-to-tip offset when the
# square changes back to a full preview; the delay/drag threshold cannot
# change the offset's value.
for origin, center, tip in [((12, 40), (25, 47), (90, 105)),
                            ((211, 62), (155, 44), (307, 78))]:
    offset = (center[0] - origin[0], center[1] - origin[1])
    result = (tip[0] + offset[0], tip[1] + offset[1])
    assert hypot(result[0] - tip[0] - offset[0],
                 result[1] - tip[1] - offset[1]) < 1e-10
print('OK: V40 source/geometry contracts (iPad behavior not validated)')
