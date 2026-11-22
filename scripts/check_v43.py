"""V43 source integration checks; hardware behavior requires iPad/Pencil."""
from pathlib import Path
p = Path(__file__).resolve().parent.parent / 'GoodNotesBetaV43.swiftpm/Sources'
v = (p / 'NotebookView.swift').read_text()
assert 'PenButtonTransition.action(current: tool.rawValue' in v
assert 'select(lastNonEraserTool, from: sender)' in v
assert 'UserDefaults.standard.set(remembered.rawValue, forKey: PreferenceKey.lastDrawingTool)' in v
assert 'lastFeedbackSnapAnchor = nil' in v and 'tip: point' in v
assert 'dockHoldOrigin = dockTouchOrigin' in v and 'dockGripOffset = .zero' not in v
assert 'hoverOverlay.location = .zero' in v
assert 'SelectionGeometry.contains(end, polygon: selectionPath)' in v
assert 'pagePoints = laserOverlay.marks[index].points.map(normalized)' in v
assert 'self == .text || self == .forms || self == .note' in v
assert 'if kind == .laser {\n                // Laser has no Bar 3.' in v
assert 'PenSwatchButton(frame: .zero)' in (p / 'NoteColorDock.swift').read_text()
assert 'ctx.addPath(TapeNib.sweptPath' in (p / 'PenDockView.swift').read_text()
print('OK: V43 integration checks (not an iPad/Pencil test)')
