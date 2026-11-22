"""V46 integration checks, not a Pencil/iPad behavioral test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
p = root / 'GoodNotesBetaV46.swiftpm/Sources'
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
print('OK: V46 source integration; iPad/Pencil behavior NOT verified')
# V46: check the guarded code paths as well as the retained V45 affordances.
assert 'if let kind = preparedPanelKind {' in v and 'opener = preparedButtons.first' in v
assert 'self.consumedWindowTouches.insert(touch)' in v and 'self.suppressWindowHoverImmediately()' in v
assert 'if stroke.isNote { return lasso && lassoIncludeNotes }' in v
assert 'if stroke.isNote || stroke.noteParent != eraserNoteID { return [stroke] }' in v
assert 'strokeStartSnap = tool == .drawShape &&' in v
assert 'let canDragInside = selectionResize || selectionDirectShape == nil || filledShape' in v
assert 'selectionBar.noteAction = notes.count == 1' in v
assert 'panel.activeColors = Set(selectedStrokes.filter' in v
assert 'let combined = CGMutablePath()' in v and 'ctx.addPath(path)' in v
assert 'preparedPanel.pinAnimationToPointer()' in v
assert 'layoutPreparedPanel()' in v and 'private let preparedPanel = AccessoryBubble(frame: .zero)' in v
assert 'layer.shadowOpacity' in (p / 'StickyNoteColorPanel.swift').read_text()
assert 'highlightsSurface' not in (p / 'StickyNoteColorPanel.swift').read_text()
assert 'radius: CGFloat = 187' in v and 'positionSqueezeRing(at: location)' in v
assert 'UIImage(named: "BWNoteColor", in: .module' in v
assert 'guard distance > threshold || draggingFloating else { return }' in v
