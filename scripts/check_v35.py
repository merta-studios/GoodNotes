"""V35 source regression checks; iOS-SDK workflow performs actual Swift type-check."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '35'
p = root / 'GoodNotesBetaV35.swiftpm/Sources'
canvas = (p / 'NotebookView.swift').read_text()
settings = (p / 'PenSettingsViewController.swift').read_text()
profile = (p / 'PenPreferences.swift').read_text()
for marker in ('UIPanGestureRecognizer(target: self, action: #selector(dragFloating(_:)))',
               'lastNonEraserTool = newTool', 'pencilPressure: options.pencilPressure',
               'tapeRolls = [rolls[0], rolls[0]]', 'tapeRolls = [angle, angle]',
               'shape.anchors()', 'page.strokes[index].isClosedFragment = true'):
    assert marker in canvas, marker
assert 'lastNonEraserTool = tool' not in canvas
assert 'if details { refreshDetailControls() }' in settings
for marker in ('Apple Pencil Features', 'Auf Aufdrücken reagieren',
               'Mit Stiftneigung schraffieren', '"Minimal", "25%", "50%", "75%", "Maximal"'):
    assert marker in settings, marker
for marker in ('pencilPressure = (try? c.decode', 'pencilTilt = (try? c.decode'):
    assert marker in profile, marker
for suffix in ('Color', 'Black', 'White'):
    name = f'BWDrawShape{suffix}.png'
    assert (root / f'GoodNotesBetaV35.swiftpm/Resources/ToolIcons.xcassets/BWDrawShape{suffix}.imageset/{name}').stat().st_size > 100
print('OK: V35 source invariants; device behaviors still require iPad validation')
