"""V31 source/asset contracts. Not a UIKit build or Pencil/palm hardware test."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert int((root / 'VERSION').read_text().strip()) >= 31
project = root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm"
src = project / 'Sources'
view = (src / 'NotebookView.swift').read_text()
shape = (src / 'Stroke.swift').read_text()
settings = (src / 'PenSettingsViewController.swift').read_text()
palette = (src / 'PenPaletteViewController.swift').read_text()
nib = (src / 'MarkerNib.swift').read_text()
tape = (src / 'TapeNib.swift').read_text()
grain = (src / 'PencilGrain.swift').read_text()
dock = (src / 'PenDockView.swift').read_text()
assets = project / 'Resources/ToolIcons.xcassets'

# Pencil priority: discard preexisting pan; reject palms and nearby touches.
assert 'fingers.removeAll()' in view and 'gesturePan = pan; gestureZoom = zoom' in view
assert 'touch.majorRadius < 19 && !nearPencil' in view
assert 'pencilIntentUntil = CACurrentMediaTime() + 0.7' in view
assert 'activePencil == nil, scrubOriginal == nil' in view

# A closed outline split at its cyclic seam is rejoined into one chain; only
# recognized shape fragments bypass the ordinary freehand Bezier painter.
assert 'if closed && pieces.count > 1' in shape
assert 'pieces.insert(tail + Array(head.dropFirst()), at: 0)' in shape
assert 'simplifiedFragment(segment, tolerance: 0.00055)' in shape
assert 'stroke.tool == .tape || stroke.wasShapeFragment' in view
assert 'stroke.wasPrecisionClipped {' not in view.split('if appearance.pattern == .dashed { ctx.setLineDash', 1)[1]
assert 'for anchor in shape.anchors()' not in view
assert 'let step = max(1, points.count / 256)' not in view
assert 'let snapRadius: CGFloat = closingFragment ? 25 : 15' in view
assert 'mergingFragment = (candidate.id, end)' in view
assert 'let joined: [StrokeSample] = leading + Array(trailing.dropFirst())' in view
assert 'clippedHandleIndices = Array(joined.indices)' in view
assert 'selectionPath = joined.map(\\.point)' in view
assert 'page.strokes[index].isClosedFragment = true' in view
assert 'now - lastSelectionSnapTime > 0.32' in view

# Haptics are tied to successful user actions (not just passive hover).
assert 'panel.onInteraction = { [weak self] button, pencil in' in view
assert 'self.interactionFeedback(source, pencil: source.wasPressedByPencil)' in view
assert 'onInteraction?(close, close.wasPressedByPencil)' in settings
assert 'onInteraction?(back, back.wasPressedByPencil)' in palette
assert 'sendActions(for: .touchDown)' in settings
assert 'private final class FeedbackSlider: UISlider' in settings
assert 'self.onInteraction?(control, pencil)' in settings
assert 'onInteraction(sender, sender.wasPressedByPencil)' in palette

# Dock exclusion, stationary toolbar, type persistence and icon parity.
assert 'dockHold.minimumPressDuration = 0.32' in view
assert 'dockHold.allowableMovement = 56' in view
assert 'let threshold: CGFloat = 18' in view
assert 'dockHoldOrigin = dockTouchOrigin' in view
assert '!penDock.colorsScroll.bounds.contains(point)' in view
assert 'let gap: CGFloat = 5' in view
assert 'select(.fineliner, from: sender)' in view
assert 'lastNonEraserTool = newTool' in view
assert 'lastDrawingTool' in view and 'goodnotes.penSettingsV15' in (src / 'PenPreferences.swift').read_text()
assert 'extraEraserIcons[index].frame' in view and 'extraLassoIcons[index].frame' in view
assert 'BWPenColor' in view and 'BWTapeColor' in view
assert 'case .shape: icon = "BWDrawShape"' in dock
assert (assets / 'DrawShape.imageset/draw-shape.png').read_bytes() == \
       (assets / 'BWDrawShapeColor.imageset/BWDrawShapeColor.png').read_bytes()

# Marker preview: yellow round and tapered rotating rounded mode, unchanged
# actual round stroke. Pencil dots have width-independent size, round upright
# distribution and stable hover seed. Tape uses its oval in ink and hover.
assert 'UIColor(red: 0.97, green: 0.82, blue: 0.20, alpha: 0.5)' in settings
assert 'MarkerNib.sweptPath(points: points, widths: widths, rolls: rolls)' in settings
assert 'static func sweptPath(points: [CGPoint], widths: [CGFloat]' in nib
assert 'let dot: CGFloat = 0.48 + random() * 0.45' in grain
assert 'let minor = radius * (1 - 0.13 * tilt)' in grain
assert 'softenedForce += (rawForce - softenedForce) * 0.23' in view
assert 'previewOverlay.grainSeed = UInt64(bitPattern: Int64(hoverGrainSequence))' in view
assert 'PencilGrain.draw(in: ctx, at: point' in settings
assert 'TapeNib.sweptPath(points: tapePoints' in view
assert 'TapeNib.sweptPath(points: [location]' in view
assert 'let halfWidth = max(1.0, halfHeight * 0.095)' in tape
assert 'let halfHeight = max(4, height * 0.5)' in tape
assert 'ctx.translateBy(x: 0, y: 3)' in view
assert 'if stroke.tool == .highlighter { return 0 }' in view
assert 'if stroke.tool == .tape { return 2 }' in view
assert 'stroke.tool == .tape && appearance.tapeRevealed ? 0.25 : 1' in view
assert 'if pencil && (tool != .lasso || !extraLassoFilters[2])' in view
print('OK: V31 palms, connected fragments, endpoint snaps, controls, previews and tape layers')
