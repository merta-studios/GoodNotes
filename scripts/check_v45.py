"""V45 integration checks, not a Pencil/iPad behavioral test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
p = root / 'GoodNotesBetaV45.swiftpm/Sources'
v = (p / 'NotebookView.swift').read_text()
assert 'select(lastNonEraserTool, from: sender)' in v
assert 'hold.initialLocation(in: self)' in v and 'dockFollowLink' in v
assert 'StickyNoteGeometry.make(at:' in v
assert 'noteParent = page.strokes.last(where:' in v
assert 'dropTargetNoteID' in v and 'drawCachedInk' in v
assert 'if stroke.isNote || stroke.noteParent != nil { return 3 }' in v
assert 'suppressHoverUntilLift' in v
assert 'noteAction' in (p / 'SelectionControls.swift').read_text()
assert 'Tilt spreads ROUND grains' in (p / 'PencilGrain.swift').read_text()
assert 'ctx.setLineWidth(width)' in v
assert 'Einklappen' in (root / 'Design/Notizzettel-Regeln.md').read_text()
assert 'selectedParents = Set(selectedStrokes' in v
assert 'if internalIDs.isEmpty, let source' in v
assert 'staysInside' in v and 'resizedNote' in v
assert 'StickyNoteColorPanel()' in v and 'if page.strokes[index].isNote { continue }' in v
assert 'comingFromLaser' in v and 'comingFromLasso' in v
assert 'laserOverlay.marksOpacity' in v and 'fadeLaserMarksStep' in v
assert 'closePreparedPanel(restoreTool:' in v and 'showPreparedPanel(kind)' in v
assert 'NoteColorDock.colors' in (p / 'StickyNoteColorPanel.swift').read_text()
assert 'particleScale:' in (p / 'PencilGrain.swift').read_text()
assert 'B01DuplicateGreen' in (p / 'SelectionControls.swift').read_text()
print('OK: V45 source integration; iPad/Pencil behavior NOT verified')
