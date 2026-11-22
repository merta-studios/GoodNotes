"""V44 integration checks, not a Pencil/iPad behavioral test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
p = root / 'GoodNotesBetaV44.swiftpm/Sources'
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
print('OK: V44 source integration; iPad/Pencil behavior NOT verified')
