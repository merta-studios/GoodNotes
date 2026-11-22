"""V42 implementation contracts; device/Pencil behavior must be tested on iPad."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '42'
p = root / 'GoodNotesBetaV42.swiftpm/Sources'
view = (p / 'NotebookView.swift').read_text()
switch = (p / 'EraserControls.swift').read_text()
geometry = (p / 'SelectionGeometry.swift').read_text()
assert 'PenButtonTransition.action(current: tool.rawValue' in view
assert 'PenButtonTransition.remembered(previous: previousInk?.rawValue' in view
assert 'lastFeedbackSnapAnchor = anchor' in view
assert 'dockGripOffset = .zero' in view and 'dockHoldOrigin = dockTouchOrigin' in view
assert 'final class PencilSwitch: UIControl' in switch and 'sendActions(for: .valueChanged)' in switch
assert 'laserOverlay.contact = nil' in view
assert 'ctx.addLines(between: points)' in view
assert 'SelectionCoverage.fraction(points: points' in geometry
assert 'contains: containsCenter) >= 0.23' in geometry
assert 'consumedWindowTouches.insert(touch)' in view
assert 'window.addSubview(container)' in (p / 'PenPaletteViewController.swift').read_text()
assert (p / 'NoteColorDock.swift').read_text().count('goodnotes.noteColorIndex') == 2
assert 'pointMode: false' in view
print('OK: V42 source contracts; iPad behavior NOT validated')
