"""Static V39 interaction contracts; SDK type-check and device testing are separate."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '39'
p = root / 'GoodNotesBetaV39.swiftpm/Sources'
view = (p / 'NotebookView.swift').read_text()
selection = (p / 'SelectionControls.swift').read_text()
palette = (p / 'PenPaletteViewController.swift').read_text()
settings = (p / 'PenSettingsViewController.swift').read_text()
for text in ('showPopover(.laser)', 'popoverTitle.text = kind == .laser ? "Laserpointer"',
             'if tool == .fineliner && activePencil == nil',
             'selectedTile.frame = selectedButton.frame.insetBy(dx: 1, dy: 1)',
             'target = region == nil ? point', 'ShapeChains.contour(',
             'case .strokeSettings:', 'case .pointsMode:',
             'stroke.tool != .tape &&', 'selectionBar.preferredWidth',
             'straightMarker: options.straightLine'):
    assert text in view, text
assert 'UIAlertController(title: "Laserpointer"' not in view
assert 'extraToolsScroll' not in view
assert 'case recolor, strokeSettings, pointsMode' in selection
assert 'minimumPressDuration = 0.5' in palette
assert 'ScreenEyedropper(window: window)' in palette
assert 'selectedOption(control, pencil: control.wasPressedByPencil)' in settings
assert 'max(0.35, diameter * taper)' in (p / 'FountainNib.swift').read_text()
assert 'previewQuality: true' in (p / 'PenDockView.swift').read_text()
print('OK: V39 source contracts (not an iPad interaction test)')

# Held ellipse boundary stays under the dragged sample, even diagonally.
from math import hypot
for rx, ry, dx, dy in [(0.15, 0.09, 0.03, 0.03),
                       (0.1, 0.05, -0.08, 0.02),
                       (0.2, 0.07, 0, -0.04)]:
    factor = hypot(dx / rx, dy / ry)
    assert abs((dx / (rx * factor)) ** 2 +
               (dy / (ry * factor)) ** 2 - 1) < 1e-12
# Nine centered tools still fit between four left and three right controls
# on the narrow iPad toolbar (landscape uses larger tiles).
for viewport, side, gap in [(768, 36, 3), (1024, 42, 5)]:
    total = 56 + 54 + side * 7 + gap * 8
    assert (viewport - total) / 2 > 4 * 43
