"""V51 integration checks, not a Pencil/iPad behavioral test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
p = root / 'GoodNotesBetaV51.swiftpm/Sources'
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
# V51: check the guarded code paths as well as the retained V45 affordances.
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
assert 'radius: CGFloat = 159' in v and 'positionSqueezeRing(at: location)' in v
assert 'UIImage(named: "BWNoteColor", in: .module' in v
assert 'guard distance > threshold || draggingFloating else { return }' in v

assert 'closePopover(animated: true) // Always use the animated dismissal.' in v
assert 'closePenPanel(animated: sameOpener)' in v
assert 'closePreparedPanel(restoreTool: true)' in v
assert 'if draggingFloating { return self }' in v
assert 'dropTargetNoteID != nil || dragSourceNoteID != nil)' in v
assert 'let parentID = transferring ? dropTargetNoteID : stroke.noteParent' in v
assert 'insideInk ?? sourceNote?.id' in v
assert 'let effectiveRadius: CGFloat = paintedRadius' in v
assert 'let radius: CGFloat = 159' in v
assert 'let corner: CGFloat = 8' in (p / 'EraserControls.swift').read_text()
tape_preview = (p / 'PenDockView.swift').read_text()
assert 'let widthAtTen = min(25, 16 + min(10, millimeters) * 0.90)' in tape_preview
assert 'let scale = millimeters <= 10 ? CGFloat(1) : max(0.62, 10 / millimeters)' in tape_preview
assert 'let ovalHeight = max(2.2, 3.8 * scale)' in tape_preview
assert 'let pressureFactor = uprightSmall' in (p / 'PencilGrain.swift').read_text()
assert 'let level = CGFloat(max(0, min(4, sensitivity))) / 4' in (p / 'FountainNib.swift').read_text()

for name in ('NoteFold', 'NoteUnfold'):
    assert (root / f'GoodNotesBetaV51.swiftpm/Resources/ToolIcons.xcassets/{name}.imageset/{name}.png').stat().st_size > 8000
assert 'let onCopy = selectionResize' in v
assert 'onFormerBar3' not in v
assert 'kept.noteParent = stroke.noteParent' in v
assert 'pageFrame.width / 720' in v
assert 'previewOverlay.eraserNoteClip = screenRect(sheet)' in v
assert 'ctx.clip(to: eraserNoteClip)' in v
assert 'if wasSquare && !square { dockGripOffset = .zero }' in v
assert 'setDockCenterImmediately(point)' in v
assert 'CATransaction.setDisableActions(true)' in v

# Regression guards for this iteration: source contracts, not live device tests.
assert 'button.addTarget(self, action: #selector(pressedFamily(_:)), for: .touchUpInside)' in (p / 'PenDockView.swift').read_text()
assert 'let onToolbar = [self.barContainer' in v
assert 'dockPreviewWaitingForMotion' in v and 'dockPreviewHoldPoint' in v
assert 'let internalHit = SelectionGeometry.hit' in v
assert 'if !cancelled && !transformRotation' in v
assert 'for step in 1...24' in (p / 'EraserControls.swift').read_text()

# Device reports prompted these guards; this is NOT a physical Pencil test.
assert 'canvasFeedback.pathCompleted(at: location)' in v
assert 'guard !dockPreviewWaitingForMotion else { return }' in v
assert 'let step = 1 - exp(-dt / 0.10)' in v
assert 'animateToolRow(from: rowStart, to: rowTarget)' in v
assert 'if !animatingToolRow {' in v
assert 'insertSubview(previewOverlay, belowSubview: floatingBar)' in v
assert 'windowDismissalLiftObserved && !shadowContact' in v
assert 'self.startLaserLine(touch)' in v and 'self.endLaserLine(touch)' in v
assert 'control.cancelTracking(with: nil)' not in v
assert 'let painted = TapeNib.sweptPath(points: positions' in v
assert 'painted.contains(screen, using: .winding, transform: .identity)' in v
assert 'let widePressed =' in (p / 'PencilGrain.swift').read_text()
assert '? sqrt(min(1, max(0, touch.force / touch.maximumPossibleForce)))' in v
assert 'kept.noteParent = stroke.noteParent' in v

assert 'dockReentering' not in v and 'dockOriginalGripOffset' not in v
assert 'dockPreviewWaitingForMotion' in v and 'dockPreviewHoldPoint' in v
assert 'let laserBlocked = suppressHoverUntilLift || anyWindowOpen || draggingFloating ||' in v
assert 'tappableNoteGeometry($0)' in v and 'sourceNote?.id' in v
assert 'insertSubview(laserOverlay, belowSubview: floatingBar)' in v
assert 'laserOverlay.layer.zPosition = 1000' not in v
assert 'laserPositionIsAllowed' in v and 'laserOcclusionRects()' in v
assert 'pathBreaks' in v and 'ctx.clip(to: visiblePaper)' in v
assert 'laserWindowOpen' in v and '!laserWindowOpen' in v
assert 'activeTextInputFrames' in v
assert 'view is UITextField || view is UITextView' in v
assert 'selectedTile.frame = previousTileFrame' in v
assert 'selectedTile.frame = oldTile' in v

# V51: fountain preview is one real nib stamp, and both force/sensitivity
# increase width monotonically instead of thinning the configured baseline.
fountain = (p / 'FountainNib.swift').read_text()
assert 'let positiveGain = 0.12 + 2.55 * level' in fountain
assert 'return 1 + physicalForce * positiveGain' in fountain
assert 'FountainNib.sweptPath(points: [location]' in v
assert 'forces: [fountainForce]' in v
assert 'let length = max(3, inkDiameter * 1.65)' not in v
for force in (0.0, 0.1, 0.3, 0.42, 0.7, 1.0):
    factors = [1 + force * (0.12 + 2.55 * level / 4) for level in range(5)]
    assert factors == sorted(factors)

# V51: a note-owned shape's line is directly draggable, but anchor edits are
# clamped and cannot transfer its parent. The fold follows the supplied sketch.
notes = (p / 'StickyNoteGeometry.swift').read_text()
assert 'let directInkDrag = selectionDirectShape != nil && onSelectedInk' in v
assert 'StickyNoteGeometry.clamp(point, to: parentNote)' in v
assert 'editingNotePoint' in v and 'if !editingNotePoint && !transformRotation' in v
assert 'StickyNoteGeometry.constrained(shape, to: parentNote)' in v
assert 'foldCutoutTriangle' in notes and 'foldTriangle' in notes
assert 'CGPoint(x: rect.maxX - fold, y: rect.maxY - fold)' in notes
assert 'CGPoint(x: rect.maxX, y: rect.maxY - fold)' in notes
assert 'CGPoint(x: rect.maxX - fold, y: rect.maxY)' in notes
assert 'body.usesEvenOddFillRule = true' in v
assert 'ctx.clip(using: .evenOdd)' in v
assert 'ctx.addPath(outline.cgPath)' in v
assert 'remainder.append(UIBezierPath(rect: foldRect))' in v
assert 'remainder.usesEvenOddFillRule = true' in v
assert 'return x + y <= 1' in notes
assert 'foldSizeInPage' in notes
assert 'note.noteCollapsed ? CGFloat(9) : CGFloat(13)' in notes

print('OK: V51 source integration; iPad/Pencil behavior NOT verified')
