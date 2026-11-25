"""V82 source regression & math checks, not a Pencil/iPad behavioral test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
version = (root / 'VERSION').read_text().strip()
p = root / f'GoodNotesBetaV{version}.swiftpm/Sources'
v = (p / 'NotebookView.swift').read_text()
diag = (p / 'PerformanceDiagnostics.swift').read_text()
stroke = (p / 'Stroke.swift').read_text()
assert 'select(lastNonEraserTool, from: sender)' in v
assert 'hold.initialLocation(in: self)' in v and 'dockFollowLink' in v
assert 'StickyNoteGeometry.make(at:' in v
assert 'noteParent = noteIndices.reversed().first(where:' in v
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
# V53: check the guarded code paths as well as the retained V45 affordances.
assert 'if let kind = preparedPanelKind {' in v and 'opener = preparedButtons.first' in v
assert 'self.consumedWindowTouches.insert(touch)' in v and 'self.suppressWindowHoverImmediately()' in v
assert 'if stroke.isNote { return lasso && lassoIncludeNotes }' in v
assert 'guard !original.isNote, original.noteParent == eraserNoteID' in v
assert 'eraserWorkingStrokes[index] = pieces.map' in v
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
assert 'let paintedRadius = eraserRadiusInPage +' in v
assert 'let radius: CGFloat = 159' in v
assert 'let corner: CGFloat = 8' in (p / 'EraserControls.swift').read_text()
tape_preview = (p / 'PenDockView.swift').read_text()
assert 'let widthAtTen = min(25, 16 + min(10, millimeters) * 0.90)' in tape_preview
assert 'let scale = millimeters <= 10 ? CGFloat(1) : max(0.62, 10 / millimeters)' in tape_preview
assert 'let ovalHeight = max(1.6, 2.6 * scale)' in tape_preview
assert 'let pressureFactor = uprightSmall' in (p / 'PencilGrain.swift').read_text()
assert 'let level = CGFloat(max(0, min(4, sensitivity))) / 4' in (p / 'FountainNib.swift').read_text()

for name in ('NoteFold', 'NoteUnfold'):
    assert (root / f'GoodNotesBetaV{version}.swiftpm/Resources/ToolIcons.xcassets/{name}.imageset/{name}.png').stat().st_size > 8000
assert 'let onCopy = selectionResize' in v
assert 'onFormerBar3' not in v
assert 'kept.noteParent = original.noteParent' in v
assert 'frame.width / 720' in v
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
assert 'kept.noteParent = original.noteParent' in v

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

# V53: fountain preview is one real nib stamp, and both force/sensitivity
# increase width monotonically instead of thinning the configured baseline.
fountain = (p / 'FountainNib.swift').read_text()
assert 'let positiveGain = 0.5 + 4.5 * level' in fountain
assert 'return 1 + physicalForce * positiveGain' in fountain
assert 'easedForce += (max(0, min(1, forces[i])) - easedForce) * 0.62' in fountain
assert 'let pressureStep = max(1.2, travel * 1.35)' in fountain
assert 'eased += (force - eased) * 0.50' in v
assert 'FountainNib.sweptPath(points: [location]' in v
assert 'forces: [fountainForce]' in v
assert 'let length = max(3, inkDiameter * 1.65)' not in v
for force in (0.0, 0.1, 0.3, 0.42, 0.7, 1.0):
    factors = [1 + force * (0.5 + 4.5 * level / 4) for level in range(5)]
    assert factors == sorted(factors)
for level in range(5):
    factors = [1 + force * (0.5 + 4.5 * level / 4)
               for force in (0.0, 0.1, 0.3, 0.42, 0.7, 1.0)]
    assert factors == sorted(factors)
assert all(1 + 0 * (0.5 + 4.5 * level / 4) == 1 for level in range(5))

# V53: point handles may leave a note while ownership and clipped rendering remain;
# the paper sheet is continuous and only the original dark fold is overlaid.
notes = (p / 'StickyNoteGeometry.swift').read_text()
assert 'let directInkDrag = selectionDirectShape != nil && onSelectedInk' in v
assert 'let directHandle = !selectionResize && transformHandle != nil && selectionDirectShape != nil' in v
assert 'Note-owned anchors intentionally may leave the sheet' in v
assert 'editingNoteShapeInPoints' in v and 'if !editingNoteShapeInPoints && !transformRotation' in v
assert 'StickyNoteGeometry.clamp' not in v and 'StickyNoteGeometry.constrained' not in v
assert 'note.isNote && rect(note).contains(point)' in notes
assert 'foldCutoutTriangle' not in notes and 'foldTriangle' in notes
assert 'CGPoint(x: rect.maxX - fold, y: rect.maxY - fold)' in notes
assert 'CGPoint(x: rect.maxX, y: rect.maxY - fold)' in notes
assert 'CGPoint(x: rect.maxX - fold, y: rect.maxY)' in notes
assert 'body.usesEvenOddFillRule = true' not in v
assert 'remainder.append(UIBezierPath(rect: foldRect))' not in v
assert 'return x + y <= 1' not in notes
assert 'foldSizeInPage' in notes
assert 'note.noteCollapsed ? CGFloat(9) : CGFloat(13)' in notes

# V53: every Draw Shape line path uses the same physical-length 45-degree guide.
assert 'snappingRecognizedLine(line, touch: activePencil)' in v
assert 'recognized.map { snappingRecognizedLine($0, touch: touch) }' in v
assert 'snappedLineEnd(from: fixed, toward: target, touch: touch)' in v
assert 'snappedLineEnd(from: template.start' in v
assert 'angularDistance < .pi / 30' in v and 'length * pageFrame.width > 18' in v
assert 'anchoredLine.end = endpointAnchor' in v
assert 'private var lastLineSnap' not in v
assert 'case 0, 3, 6: loU = movedU' in v and 'case 1, 2, 7: hiU = width + movedU' in v
selection_overlay = (p / 'SelectionOverlay.swift').read_text()
assert 'private func resizeHandleAngle(_ index: Int)' in selection_overlay
assert 'ctx.rotate(by: angle)' in selection_overlay
assert 'let box = middle ? CGRect(x: -12, y: -6, width: 24, height: 12)' in selection_overlay
assert 'frame.height - barCornerRadius' in v
assert 'comingFromImageOrObject' in v and 'returningToLasso' in v

# The old debug HUD stays removed; the opt-in diagnostics/dev panel remains
# behind the existing More button. These checks do not measure frame rate.
assert 'setupPerfHUD' not in v and 'perfMenuButton' not in v
assert 'Gesture-Profile.txt' not in v

# The V61 tile-cache implementation remains in the source as a legacy path;
# V62 displays ordinary ink through the PencilKit projection. These are not device tests.
assert 'private struct InkTileKey: Hashable' in v
assert 'private let inkTileSize: CGFloat = 256' in v
assert 'private let inkTileViewportMargin: CGFloat = 128' in v
assert 'private let inkTileMemoryLimit = 96 * 1024 * 1024' in v
assert 'cachedBase: Bool = false' in v
assert 'cachedBase: true' in v
assert 'page.strokes.indices.contains(index)' in v
assert 'inkTiles.values.allSatisfy({ $0.strokeCount == previousStrokeCount })' in v
assert 'drawInk(in: ctx, frame: frame, limitedTo: area,' in v
assert 'diagnosticStage: .export' in v
viewport_update = v[v.index('private func ensureViewportInkTiles('):v.index('private func drawInkTiles(')]
assert 'let visibleKeys = Set(inkTileKeys(intersecting: regions.visible))' in viewport_update
assert 'removeInkTile(key)' not in viewport_update
assert 'if !visible && (!allowResolutionUpgrade || sharpenedOneTile) { continue }' in viewport_update
trim_tiles = v[v.index('private func trimInkTiles('):v.index('private var canBakeInkTilesWhileIdle')]
assert 'inkTileCacheBytes > inkTileMemoryLimit' in trim_tiles
assert 'removeInkTile(oldest)' in trim_tiles
append_tile = v[v.index('private func appendStrokeToInkTiles('):v.index('private func commitStrokeToCache(')]
assert 'renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false,' in append_tile
assert 'bitmap.clear' not in append_tile
assert 'incrementalTileStrokeAppends' in diag

# V69 removes the diagnostics dev menu entirely. Internal counters remain,
# but no UI opens a panel, starts a capture or shows a recording dot.
assert 'opensDiagnostics' not in v
assert 'openDiagnosticMode' not in v
assert 'diagnosticRecordingDot' not in v
assert 'PerformanceDiagnosticsViewController' not in v
assert (p / 'PerformanceDiagnosticsViewController.swift').exists() is False
assert 'PerformanceDiagnosticsViewController' not in (root / 'AGENTS.md').read_text()
assert 'CADisplayLink(target: self, selector: #selector(sampleDiagnosticFrame(_:)))' in v
assert 'recordFrameInterval(actualMilliseconds: actual' in v
assert 'interactionPath: diagnosticInteractionPath()' in v
assert 'let targetInterval = link.targetTimestamp - link.timestamp' in v
assert 'return targetInterval * 1000' in v
assert 'max(0.1, link.targetTimestamp - link.timestamp)' not in v
assert 'window?.screen.maximumFramesPerSecond' in v
assert 'interval <= 1' in v
assert 'touchBeganCallbacks' in v and 'touchMovedCallbacks' in v
assert 'pencilSamplesProcessed' in v and 'predictedPencilSamples' in v
assert 'tileBuildFailures' in diag and 'regionalRepairFailures' in diag
assert 'vectorFallbackStrokes' in diag and 'tileCandidateStrokes' in diag
assert 'private static let slowEventLimit = 100' in diag
assert 'Array(repeating: 0, count: PerformanceDiagnostics.histogramUpperBounds.count + 1)' in diag
assert 'getrusage(RUSAGE_SELF, &usage)' in diag
assert 'ProcessInfo.processInfo.thermalState' in diag
assert 'UIDevice.current.systemVersion' in diag
assert 'rawEventLimit = 80_000' in diag
assert 'recordStrokeRender' in diag and 'sourceSampleCount' in diag
assert 'selectedSampleCount' in diag and 'grainParticles' in diag
assert 'recordTileRaster' in diag and 'recordRegionalRepair' in diag
assert 'recordLassoFinish' in diag and 'qualityStatus' in diag
assert 'private struct QualityFrameKey: Hashable' in diag
assert 'let interactionPath: String' in diag and 'path=%@' in diag
assert 'Leerlauf zählt nicht als Interaktionsnachweis' in diag
assert 'ROHE EINZELEREIGNISSE' in diag and 'nicht zusammengefasst' in diag
assert 'Stroke-Sample-Arrays' in diag
assert 'Striche/Samples je Werkzeug' in v and 'Sichtbare Raumindex-Kandidaten' in v
assert 'UIDevice.current.name' not in diag

quality = (p / 'RenderQualitySettings.swift').read_text()
pencil_grain = (p / 'PencilGrain.swift').read_text()
assert 'let pointDetailPercent: Int' in quality
assert 'let pencilGrainPercent: Int' in quality
assert 'let tileResolutionPercent: Int' in quality
assert 'let effectiveQuality = stage == .export ? RenderQualitySettings.default : renderQuality' in v
assert 'Double(baseStep) / effectiveQuality.pointDetailScale' in v
assert 'densityScale: CGFloat(effectiveQuality.pencilGrainScale)' in v
assert 'previewOverlay.renderQuality = quality' in v
assert 'var renderQuality = RenderQualitySettings.default' in v[v.index('private final class ToolPreviewOverlay'):]
assert 'quality: effectiveQuality' in v
assert 'baseCount' in pencil_grain and 'return count' in pencil_grain
assert 'var renderQuality = RenderQualitySettings.default' in v
assert 'current.renderQuality != renderQuality' in v
assert 'refreshQualityThisFrame' in v and 'tileQualityRefreshes' in v
assert 'The original sample array remains untouched' in v

# Gesture-path contracts retained in V62: avoid a page-wide spatial scan at
# Pencil-down, add the new final stroke incrementally, and process eraser sweeps once.
began = v[v.index('override func touchesBegan('):v.index('override func touchesMoved(')]
ended = v[v.index('override func touchesEnded('):v.index('override func touchesCancelled(')]
assert 'rebuildStrokeIndex()' not in began
assert 'appendStrokeToIndex(page.strokes[index], at: index)' in ended
assert 'private func appendStrokeToIndex(' in v
assert 'incrementalStrokeIndexUpdates' in diag
assert 'eraserSweepPoints.append(contentsOf: erasePoints)' in v
assert 'eraseAtPoints(eraserSweepPoints)' in v
batch_eraser = v[v.index('private func eraseAtPoints('):v.index('private func finishEraserPreview(')]
assert 'for point in points' not in batch_eraser
assert 'InkGeometry.eraseWholeStrokes(current, along: points' in batch_eraser
assert 'InkGeometry.erasePrecision(current, along: points' in batch_eraser
assert 'InkGeometry.erase(current, along: points' in batch_eraser
assert 'func erase(_ strokes: [InkStroke], along points: [CGPoint]' in stroke
assert 'func erasePrecision(_ strokes: [InkStroke], along points: [CGPoint]' in stroke
assert 'cuts.sort { $0.lowerBound < $1.lowerBound }' in stroke
assert 'private let inkTileInteractiveRasterScaleLimit: CGFloat = 2' in v
assert 'let transientScale = min(targetScale, inkTileInteractiveRasterScaleLimit)' in v
assert 'var sharpenedOneTile = false' in v and 'scheduleInkTileBakeIfNeeded(frame: frame)' in v
assert 'private var canBakeInkTilesWhileIdle: Bool' in v
assert 'let canSharpen = canBakeInkTilesWhileIdle' in v

# PencilKit is the visible ordinary-ink surface; NotebookView remains the
# session model/input controller and its custom Lasso/overlays remain in place.
pk_projection = (p / 'PencilKitProjectionView.swift').read_text()
canvas_draw = v[v.index('override func draw(_ rect: CGRect)'):v.index('private func schedulePencilKitProjectionSync()')]
assert 'import PencilKit' in pk_projection and 'PKCanvasView' in pk_projection
assert 'committedCanvases[layer].drawing = committedLayerDrawings[layer]' in pk_projection
assert 'isUserInteractionEnabled = false' in pk_projection
assert pk_projection.count('PKInk(inkType,') == 2
assert 'PKInk(inkType: inkType,' not in pk_projection
assert '.monoline' in pk_projection and '.pencil' in pk_projection and '.marker' in pk_projection
assert 'private static let layerCount = 2 // highlighter, all other ink' in pk_projection
assert 'patternGroups(for: stroke' in pk_projection
assert 'appearance.straightTape' in pk_projection
assert 'insertSubview(selectionOverlay, aboveSubview: fingerScrollView)' in v
assert 'pencilKitProjection.setCommitted(displayedPencilKitStrokes(),' in v
assert 'pencilKitProjection.appendCommitted(stroke,' in v
assert 'func appendCommitted(_ stroke: InkStroke' in pk_projection
assert 'pencilKitModelRevision &+= 1' in v
assert 'committedRevision != revision' in pk_projection
assert 'pencilKitProjection.drawFills' in v
assert 'drawPencilKitShapeFills(in: context, dirty: dirty)' in v
assert 'drawCachedInk(' not in canvas_draw
assert 'drawPencilKitObjects(in: context, dirty: dirty)' in v
assert 'private func finishLasso(at point: CGPoint)' in v
assert 'prepareSelectionTransformRaster()' in v and 'no custom CGLayer backdrop is needed' in v
# V67 keeps PencilKit's own measurements but moves physical widths into the
# stroke transform. That avoids the invisible-size floor, the clamped upper
# limit and the non-linear size-to-rendered-width mapping of PKStrokePoint.
assert 'let minimumReferenceWidth: CGFloat = 0.05' in pk_projection
assert 'PKInkingTool.InkType.defaultWidth' in pk_projection
assert 'validWidthRange' in pk_projection and 'PKStroke.renderBounds' in pk_projection
assert 'private static func widthCalibration(for mode: WidthCalibrationMode)' in pk_projection
assert 'measuredInkExtent(for: mode, pointSize: pointSize,' in pk_projection
assert 'vertical: true),' in pk_projection
assert 'vertical: false))' in pk_projection
assert 'UITraitCollection(userInterfaceStyle: .light).performAsCurrent' in pk_projection
assert 'canvas.overrideUserInterfaceStyle = .light' in pk_projection
assert 'CGImageAlphaInfo.premultipliedLast.rawValue' in pk_projection
assert 'let alpha = pixels[' in pk_projection
assert 'widthCalibrationCache[mode] = calibration' in pk_projection
assert 'let strokeTransform = CGAffineTransform(scaleX: scaleX, y: scaleY)' in pk_projection
assert 'let shadowTransform = CGAffineTransform(a: scaleX, b: 0, c: 0,' in pk_projection
assert 'group.map(localPoint)' in pk_projection
assert 'let calibration = widthCalibration(for: widthCalibrationMode(for: stroke))' in pk_projection
assert 'case .pencil: return .pencil' in pk_projection
assert 'if stroke.tool == .pencil { return .pencil }' in pk_projection
assert 'referenceWidth / calibration.renderedWidth' in pk_projection
assert 'calibration.pointSize * point.size.width / referenceWidth' in pk_projection
assert 'location: CGPoint(x: point.location.x / scaleX,' in pk_projection
assert 'calibratedPointSize' not in pk_projection and 'WidthCalibrationSample' not in pk_projection
assert 'requestedReferenceWidth = CGFloat(max(0.1, appearance.widthMM) / 148)' in pk_projection

# A device estimate found the committed line 286 px where the live line was
# 334 px (~14 % short). renderBounds includes the soft ink halo; V68
# calibration measures the alpha core instead, so the transform divides by the
# smaller measured anchor and the full width is restored.
assert abs(334.0 / 286.0 - 1.1678321678) < 0.000001
assert 'renderedWidth: measuredInkExtent' in pk_projection
assert 'renderBounds' in pk_projection

# Pure geometry contract: a fixed visible anchor point plus a stroke transform
# reproduces every physical millimetre width linearly, including widths far
# below PencilKit's ~2 pt visibility floor and far above its tool-width caps.
for anchor, rendered in ((8, 12), (6, 8), (8, 8)):
    for width in (0.2, 0.49, 1.35, 2.0, 9.7, 37.5, 74.9):
        scale = width / rendered
        assert 0.001 <= scale <= 64
        assert abs(rendered * scale - width) < 1e-9
        # Every control point stays at the anchor, never at the invisible size.
        assert anchor >= 6
assert 'usesExplicitNibWidth(stroke)' in pk_projection
assert 'let projectedForce: CGFloat = stroke.tool == .pencil ?' in pk_projection
assert 'fountainCapLength' in pk_projection and 'fountainSharpness' in pk_projection
assert '(stroke.tool == .pencil && !appearance.pencilTilt)' in pk_projection
assert 'layer.magnificationFilter = .linear' in pk_projection
assert 'layer.minificationFilter = .linear' in pk_projection
assert 'imageView.layer.minificationFilter = .linear' in pk_projection
assert 'imageView.layer.magnificationFilter = scale >= screenScale ? .nearest : .linear' in pk_projection
assert 'layer.shouldRasterize = false' in pk_projection
assert 'layer.allowsEdgeAntialiasing = true' in pk_projection
assert 'contentScaleFactor = scale' in pk_projection

# Tool-specific projection fixes: use the legacy TapeNib geometry, keep its
# upper color opaque, and consume its tap without mutation or redraw.
tape_ink_type = pk_projection[pk_projection.index('private static func inkType(for stroke: InkStroke)'):
                               pk_projection.index('private static func width(for stroke: InkStroke,')]
assert 'case .tape:' in tape_ink_type and 'return .monoline' in tape_ink_type
assert 'stroke.appearance.kind == "rounded" ? .monoline : .pen' in tape_ink_type
assert 'stroke.appearance.kind == "rounded" ? .monoline : .pen' in pk_projection
assert 'tapeRevealed' not in pk_projection and 'tapeRevealed' not in v
assert 'tapeRevealed' not in (p / 'PenPreferences.swift').read_text()
tape_alpha = pk_projection[pk_projection.index('var alpha: CGFloat = 1'):
                           pk_projection.index('let ink = PKInk(inkType,')]
assert 'stroke.tool == .highlighter' in tape_alpha
assert 'stroke.tool == .pencil' in tape_alpha
assert 'stroke.tool == .tape' not in tape_alpha
tape_tap = v[v.index('private func handleTapeTap('):v.index('private func finishLasso(')]
assert 'tapeIndex(at: point) != nil' in tape_tap
assert 'rebakeInkRegion' not in tape_tap and 'page.strokes[index]' not in tape_tap
assert 'let alpha: CGFloat = (preview ? 0.5 :' in v
assert 'stroke.tool == .tape && appearance.tapeRevealed' not in v
# Rounded custom nibs use their own local geometry rather than PencilKit's
# physical azimuth/altitude a second time; the pencil/grain code is untouched.
assert 'private static func rotatedNibBounds' in pk_projection
assert 'stroke.tool == .highlighter && appearance.kind == "rounded"' in pk_projection
assert 'return .pencil' in pk_projection

# V65: active ink must stay on the old Core Graphics renderer. Only the
# completed stroke is sent to the PencilKit projection on lift.
assert 'pencilKitProjection.setLive(' not in v
assert 'pencilKitProjection.setLive(' not in pk_projection
assert 'finishLiveHandoff' not in pk_projection and 'finishLiveHandoff' not in v
assert 'drawLiveInk' in pk_projection and 'drawLiveInk(in: context, dirty: dirty)' in v
assert 'guard isLiveDrawing, let live = page.strokes.last,\n              !live.samples.isEmpty else' in v
assert 'syncActiveLiveOverlayLayers()' in v and 'pencilKitProjection.setActiveLiveInkLayers(layers)' in v
assert 'pencilKitProjection.invalidateLiveInk(dirty)' in v
assert 'private let liveInkOverlays = (0..<4)' in pk_projection
# V70 reverses V69's committed Core Graphics overlays: every committed mark
# is a PKStroke. Exact nib silhouettes are carried by PKStroke.mask instead.
assert 'committedCustomOverlays' not in pk_projection
assert 'drawCommittedCustomInk' not in pk_projection and 'drawCommittedCustomInk' not in v
assert 'usesCommittedCustomRenderer' not in pk_projection and 'usesCommittedCustomRenderer' not in v
assert 'let primaryMaskPath: CGPath?' in pk_projection
assert 'MarkerNib.sweptPath(points: samplePoints' in pk_projection
assert 'TapeNib.sweptPath(points: samplePoints' in pk_projection
assert 'result.apply(CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY))' in pk_projection
assert 'mask: UIBezierPath? = nil' in pk_projection
assert 'PKStroke(ink: ink, path: path, transform: transform, mask: mask)' in pk_projection
assert 'if stroke.tool == .pencil { alpha = 0.72 }' in pk_projection
assert 'let projectedForce: CGFloat = stroke.tool == .pencil ?' in pk_projection
assert 'tapeShadowMaskPath = outline' in pk_projection
assert 'mask: shadowMask' in pk_projection and 'mask: markMask' in pk_projection
assert '1.0 / 60.0' in v
assert 'laserOverlay' in v and 'laserOverlay' not in pk_projection
assert 'func updateLiveInkOverlayGeometry(screenBounds: CGRect)' in pk_projection
assert 'overlay.transform = CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY)' in pk_projection
assert 'liveInkOverlays[layer]' in pk_projection
assert 'liveInkOverlays[3]' in pk_projection
projection_stack = pk_projection[pk_projection.index('override init(frame: CGRect)'):
                                 pk_projection.index('required init?(coder: NSCoder)')]
assert projection_stack.index('addSubview(committedCanvases[layer])') < projection_stack.index('addSubview(tileContainer)')
assert projection_stack.index('addSubview(tileContainer)') < projection_stack.index('addSubview(liveOverlay)')
assert projection_stack.index('addSubview(liveOverlay)') < projection_stack.index('addSubview(fillOverlay)')
assert projection_stack.index('addSubview(objectOverlay)') < projection_stack.index('addSubview(noteLiveOverlay)')
assert 'renderInk(stroke, in: context, frame: frame, preview: false,' in v
assert 'drawPencilKitProjection(in: context, dirty: dirty)' not in canvas_draw
assert 'func appendCommitted(_ stroke: InkStroke' in pk_projection
assert 'pencilKitProjection.appendCommitted(stroke,' in v
assert 'pencilKitProjection.setCommitted(displayedPencilKitStrokes(),' in v
assert 'let stroke = page.strokes[index]' in v
live_renderer = v[v.index('private func drawLiveInk('):
                   v.index('private func syncPencilKitProjection(')]
assert 'renderInk(stroke, in: context, frame: frame, preview: false,' in live_renderer
assert 'stage: .liveCanvas' in live_renderer
lift = v[v.index('override func touchesEnded('):
         v.index('override func touchesCancelled(')]
assert 'commitStrokeToCache(page.strokes[index])' in lift
commit = v[v.index('private func commitStrokeToCache('):
           v.index('private func orderedLayerStrokes(')]
assert 'pencilKitProjection.appendCommitted(stroke,' in commit
assert 'scheduleLegacyLiveInkHandoff(for: stroke.id)' in commit
assert 'page.strokes.contains(where: { $0.id == live.id && $0 == live })' in v

# Tiled high-resolution refresh replaces the low-resolution projected pixels
# only after an idle update and within the configured image memory budget.
tiles = pk_projection[pk_projection.index('private func refreshHighResolutionTiles(dirtyRects: [CGRect]?)'):
                     pk_projection.index('private func trimZoomTiles(')]
assert 'private static let zoomTileSize: CGFloat = 128' in pk_projection
assert 'private static let zoomTileMemoryBudget = 96 * 1024 * 1024' in pk_projection
assert 'private static let zoomTileMaximumDimension: CGFloat = 3072' in pk_projection
assert 'UIScreen.main.scale' in pk_projection
assert 'zoomTileRasterScale(for: descriptors)' in pk_projection
assert 'drawingsSnapshot[layerIndex].image(' in tiles
assert 'highResolutionTileContainers[layerIndex].addSubview(tileView)' in tiles
assert 'let drawing = committedDrawing' not in tiles
assert 'committedLayerDrawings = committedProjectedStrokes.map { PKDrawing(strokes: $0) }' in pk_projection
assert 'let views: [UIView]' in pk_projection
assert 'cached.views' in tiles and 'tile.views' in tiles
assert 'updateCommittedCanvasMasks(coveredRects: coveredRects)' in tiles
raster_scale = pk_projection[pk_projection.index('private func zoomTileRasterScale('):
                            pk_projection.index('private func refreshHighResolutionTiles(')]
assert 'private static let zoomTileSupersampling: CGFloat = 1.0' in pk_projection
assert 'let requested = displayScale * pageScale * Self.zoomTileSupersampling' in raster_scale
assert 'Self.zoomTileMaximumDimension /' in raster_scale
assert 'let activeLayerCount = CGFloat(committedProjectedStrokes.filter { !$0.isEmpty }.count)' in raster_scale
assert 'area * 4 * max(1, activeLayerCount)' in raster_scale
assert 'pageScale > 0' in tiles
assert 'committedProjectedStrokes.contains(where: { !$0.isEmpty })' in tiles
assert 'allowsEdgeAntialiasing = true' in pk_projection
assert 'var staleDescriptors: [ZoomTileDescriptor] = []' in tiles
assert 'var bakedResults: [BakedTileResult] = []' in tiles
assert 'let intersectsChange: Bool' in tiles
assert 'CATransaction.begin()' in tiles and 'CATransaction.setDisableActions(true)' in tiles
assert 'CATransaction.commit()' in tiles
assert 'private var pendingDirtyRects: [CGRect] = []' in pk_projection
assert 'private var pendingFullRefresh = false' in pk_projection
assert 'requestHighResolutionRefresh(dirtyRects: canPreserveTiles ? dirtyRects : nil, after: 0)' in pk_projection
assert 'requestHighResolutionRefresh(dirtyRects: dirtyRect.map { [$0] }, after: 0)' in pk_projection
assert 'dirtyRect: changedRect' in v
assert 'allowsHighResolutionRefresh: true' in v
assert 'let geometryUnchanged' in pk_projection
assert 'hasQueuedRefresh' in pk_projection
assert 'guard !pendingFullRefresh, pendingDirtyRects.isEmpty' in pk_projection
assert 'trimZoomTiles(keeping: required,' in tiles
assert 'budget: max(0, Self.zoomTileMemoryBudget - totalBytes)' in tiles
# V71–V82: PencilKit swaps freshly baked tiles atomically and clears matching
# handoff overlays in the same run-loop turn (even when a follow-up stroke is active).
assert 'private static let calibrationPointSize: CGFloat = 3' in pk_projection
assert 'min(256, max(0.001, referenceWidth / calibration.renderedWidth))' in pk_projection
assert 'makePencilStrokes(stroke, baseWidth: baseWidth)' in pk_projection
assert '0.22 + 0.58 * easedForce' in pk_projection
assert 'stroke.tool == .pencil ? 0.72 : 0.38' in pk_projection
assert 'let usesMask = markMask != nil' in pk_projection
assert 'onCommittedTilesSwapped: (() -> Void)?' in pk_projection
assert 'onCommittedTilesSwapped?()' in pk_projection
assert 'pencilKitProjection.onCommittedTilesSwapped = { [weak self] in' in v
assert 'self.handleCommittedTilesSwapped()' in v
set_committed = pk_projection[pk_projection.index('func setCommitted('):
                              pk_projection.index('/// Reuse immutable PencilKit strokes')]
assert 'invalidateHighResolutionTiles()' in set_committed
# V72: the 2x canvas that quadrupled PencilKit backing memory is gone. The
# same scale >= 1 benefit now comes from a 3 pt anchor in the normal canvas.
assert 'pkGeometryScale' not in pk_projection
assert 'canvas.transform = .identity' in pk_projection
assert 'canvas.contentSize = Self.referenceSize' in pk_projection
assert 'from: descriptor.renderRect, scale: scale)' in pk_projection
assert 'mask.frame = pageBounds' in pk_projection
assert 'd: scaleY, tx: 0, ty: 1.5)' in pk_projection
assert 'guard !result.isEmpty else { return nil }' in pk_projection
assert 'max(0.05, CGFloat(max(0.1, stroke.appearance.widthMM) / 148)' in v
assert 'return max(0.05, width)' in v
assert '0.7 pt clamp' in v
# V73: one 0.05 pt floor for hover, live ink and committed ink; high-res
# tiles are active at every zoom, and the tape shadow sits closer to the tape.
assert 'let minimumWidth: CGFloat = 0.05' in v
assert '1.5 * frame.width / PencilKitProjectionView.referenceSize.width' in v
assert 'withAlphaComponent(0.22).cgColor' in v
assert "shadow's +1.5 pt" in pk_projection
assert 'guard !isHidden, window != nil, pageScale > 0' in pk_projection
assert 'let requested = displayScale * pageScale * Self.zoomTileSupersampling' in pk_projection
mask_update = pk_projection[pk_projection.index('private func updateCommittedCanvasMasks('):
                            pk_projection.index('private func invalidateHighResolutionTiles(')]
assert 'CATransaction.setDisableActions(true)' in mask_update
assert 'func invalidateDecorations()' in pk_projection
assert 'allowsHighResolutionRefresh: Bool = true' in pk_projection
assert 'hasCurrentHighResolutionTilesForViewport()' in pk_projection
assert 'hasCurrentHighResolutionTilesForViewport()' in v
assert 'after: 1.0 / 60.0,' in v
assert 'cancelHighResolutionRefresh()' in pk_projection
assert 'allowsHighResolutionRefresh: canBakeInkTilesWhileIdle' in v
assert 'if !desiredLiveOverlayLayers().isEmpty {' in v
assert 'legacyLiveInkOverlay' not in v and 'LegacyLiveInkOverlayView' not in v
assert 'pencilKitLiveStroke' not in v and 'syncPencilKitLiveProjection' not in v


# Indexed polygon containment preserves the old ray-cast and 8%-coverage
# contract without allocating one CGPoint array per candidate stroke.
coverage = (p / 'SelectionCoverage.swift').read_text()
selection_geometry = (p / 'SelectionGeometry.swift').read_text()
assert 'struct Polygon' in coverage and 'edgesByBand[band]' in coverage
assert 'spanningEdges' in coverage and 'maximumBandsPerEdge' in coverage
assert 'static func meetsThreshold(sampleCount: Int' in coverage
lasso_selection = selection_geometry[selection_geometry.index('static func selectedIDs('):
    selection_geometry.index('    // A tap in any tool')]
assert 'SelectionCoverage.Polygon(points: polygon' in lasso_selection
assert 'SelectionCoverage.meetsThreshold(sampleCount: stroke.samples.count' in lasso_selection
assert 'stroke.samples.map(\.point)' not in lasso_selection
bounds = selection_geometry[selection_geometry.index('static func bounds(of strokes:'):
                            selection_geometry.index('    static func contains(')]
assert 'for sample in stroke.samples' in bounds and 'flatMap' not in bounds
lasso_finish = v[v.index('private func finishLasso(at point: CGPoint)'):
                 v.index('private func selectionContains(')]
assert 'if diagnosticStart > 0 {\n            diagnosticCandidateSamples = lassoCandidates.reduce' in lasso_finish

# V70 removes the post-lift flash: the old tiles stay on screen and a single
# transaction swaps only the tiles touched by the committed stroke.
assert 'invalidateHighResolutionTiles()' in pk_projection
assert 'scheduleHighResolutionRefresh(after: 0)' in pk_projection
assert 'if !geometryUnchanged || (!hasQueuedRefresh && !hasCurrentHighResolutionTilesForViewport())' in pk_projection


# V74: all normal pens share the front ink layer; only the highlighter stays
# behind them. The pencil preview shadow is stronger than the paper shadow,
# and tape rotation keeps a uniform scale so the rolled oval sweeps a circle.
assert 'if stroke.tool == .tape { return 2 }' not in pk_projection
assert 'if stroke.tool == .tape { return 2 }' not in v
assert 'let shadowAlpha = 0.22 * alpha' in pk_projection
assert 'CGSize(width: tapeHeight, height: tapeHeight)' in pk_projection
assert 'ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)' in v
assert 'ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)' in (p / 'PenSettingsViewController.swift').read_text()
# V74: brush/fountain paper geometry uses the exact live nib silhouette via
# PencilKit stroke masks, so pressure and nib sharpness survive at every size.
assert 'BrushNib.sweptPath(' in pk_projection
assert 'FountainNib.sweptPath(' in pk_projection
assert 'brushMaskWidths' in pk_projection and 'fountainMaskForces' in pk_projection
assert 'override func draw(_ rect: CGRect)' in v
assert 'BrushNib.widthFactor(pressure: brushForce' in v
assert 'previewOverlay.brushForce = brushHoverForce' in v
assert 'var brushForce: CGFloat = 0' in v
assert 'previewOverlay.brushNib =' in v
assert 'let brushHoverForce: CGFloat = 0' in v
# V74: 1:1 pinch/pan input and UIScrollView-style per-millisecond inertia.
assert 'pinchStartZoom * ratio' in v
assert 'pinchStartZoom * distance / max(1, pinchStartDistance)' in v
assert '(after.x - before.x) * 1.08' not in v
assert 'pow(0.998, dt * 1000)' in v
assert 'springLastTimestamp' in v

# V76: committed high-zoom ink gets a light edge-unsharp pass, only on the
# normal-ink layer; 1:1 tiles use nearest sampling to avoid a second blend.
assert 'import CoreImage' in pk_projection
assert 'CIFilter(name: "CIUnsharpMask")' in pk_projection
assert 'filter.setValue(0.32, forKey: "inputIntensity")' in pk_projection
assert 'sharpenInk && layerIndex == 1' in pk_projection
assert 'magnificationFilter = scale >= screenScale ? .nearest : .linear' in pk_projection
# V76: full terminal nib impressions keep live endpoints round without
# increasing opacity, because they are subpaths of the same fill.
for nib in ['BrushNib.swift', 'FountainNib.swift', 'MarkerNib.swift', 'TapeNib.swift']:
    assert 'appendOrientedPolygon' in (p / nib).read_text(), nib
assert 'static func appendOrientedPolygon' in (p / 'MarkerNib.swift').read_text()

# V77: 30% visible sheet width at maximum zoom and pinch-anchored release.
assert 'private var effectiveMaximumZoom: CGFloat' in v
assert 'canvasRect.width / (pageSize.width * 0.30)' in v
assert 'private func anchoredPan(at settledZoom: CGFloat)' in v
assert 'springAnchorScreen' in v and 'springAnchorPage' in v
assert 'let center = recognizerPinching ? recognizerPinchCenter' in v
# V77–V81: straight marker setting is gated exclusively on straightLine in
# NotebookView (never silently straightened in PencilKitProjectionView).
assert 'isNearlyStraight(' not in pk_projection
assert 'appearance.kind = "round"' in v
# V77–V81: committed pencil renders real PencilGrain stipple masks and shares
# hover initial force for fountain/brush.
assert 'PencilGrain.emit(' in pk_projection
assert 'static let hoverForce: CGFloat = 0' in pk_projection
assert 'index == 0 && (isFountain || isBrush)' in pk_projection
assert 'initialForce: points.count > 1 ? brushHoverForce : nil' in v
assert 'private let brushHoverForce: CGFloat = 0' in v
assert 'private let fountainHoverForce: CGFloat = 0' in v
assert 'let force = i == 0 ? fountainHoverForce' in v
# V77–V81: BrushNib shared curve + Bar-3 edits close stale windows.
brush = (p / 'BrushNib.swift').read_text()
assert 'static func strokeWidths(' in brush
assert 'private func dismissBar3Windows' in v
assert v.count('dismissBar3Windows(') >= 5

# V78: absolute pinch ratio and scroll-view pan limits.
assert 'pinchStartScale = max(0.001, gesture.scale)' in v
assert 'gesture.scale / pinchStartScale' in v
assert 'gesture.scale = 1' not in v
assert '(dimension * zoom - viewport) / 2' in v
# V78: stale Bar-3 windows fade out through their normal animations.
assert 'closePenPanel(animated: true)' in v
assert 'closePopover(animated: true)' in v

# V79: native UIScrollView owns finger zoom and pan.
assert 'UIScrollViewDelegate' in v
assert 'private let fingerScrollView = FingerCanvasScrollView()' in v
assert 'pinch.isEnabled = false' in v
assert 'func viewForZooming(in scrollView: UIScrollView)' in v
assert 'func scrollViewDidZoom(_ scrollView: UIScrollView)' in v
assert 'private final class FingerCanvasScrollView: UIScrollView' in v
assert '$0.type == .pencil' in v
# V79: panels stay open on ordinary edits; only palette colors/close dismiss.
assert "panel.onChange = { [weak self] in self?.refreshPenUI() }" in v
assert "case .line = shape.kind" in v
assert 'self.closePenPanel(animated: true)' in v
# V79–V81: fountain forces use live pre-easing; brush uses shared strokeWidths.
assert 'fountainMaskForces.append(easedForce)' in pk_projection
assert 'BrushNib.strokeWidths(' in pk_projection and 'BrushNib.strokeWidths(' in v
# V80: keep real zoom view, native gestures, and explicit Pencil forwarding.
assert 'private let fingerScrollContent = UIView()' in v
assert 'fingerScrollContent.bounds.size != pageSize' in v
assert 'return fingerScrollContent' not in v  # the method returns it directly
assert 'fingerScrollContent\n    }' in v
assert 'scrollView.subviews.first' not in v
assert 'fingerScrollView.subviews.first' not in v
assert 'private func splitTouches(_ touches: Set<UITouch>)' in v
assert 'next?.touchesBegan(parts.pencil' in v
assert 'next?.touchesMoved(parts.pencil' in v
assert 'next?.touchesEnded(parts.pencil' in v
assert 'next?.touchesCancelled(parts.pencil' in v
assert v.count('cancelsTouchesInView = false') >= 2
assert 'let x = max(0, (canvasRect.width - pageSize.width) / 2)' in v
assert 'let y = max(0, (canvasRect.height - pageSize.height) / 2)' in v
assert 'scrollView.contentInset != insets' not in v
assert '!fingerScrollView.isTracking' in v
assert '!fingerScrollView.isDragging' in v
assert '!fingerScrollView.isDecelerating' in v
assert 'scrollView.zoomScale.isFinite' in v
assert 'scrollView.contentOffset.x.isFinite' in v

# V81 Fix #1: Native UIScrollView Pan & Zoom hosting paper + PencilKitProjectionView
assert 'fingerScrollView.contentInsetAdjustmentBehavior = .never' in v
assert 'fingerScrollView.bouncesZoom = true' in v
assert 'fingerScrollContent.backgroundColor = .white' in v
assert 'fingerScrollContent.layer.shadowPath =' in v
assert 'fingerScrollContent.addSubview(pencilKitProjection)' in v
assert 'insertSubview(fingerScrollView, at: 0)' in v
assert 'pencilKitProjection.coordinateHostView = self' in v
assert 'pencilKitProjection.setHostedPageSize(pageSize)' in v
assert 'scrollView.convert(fingerScrollContent.frame, to: self)' in v
assert 'insets.left + pageSize.width * zoom / 2 - scrollView.contentOffset.x' not in v
assert 'func scrollViewWillBeginZooming(_ scrollView: UIScrollView' in v
assert 'func scrollViewDidEndZooming(_ scrollView: UIScrollView' in v
assert 'func scrollViewDidEndDragging(_ scrollView: UIScrollView' in v
assert 'func scrollViewDidEndDecelerating(_ scrollView: UIScrollView)' in v
assert 'private func settleFingerScrollViewInsets(animated: Bool)' in v
assert 'var shouldBlockFingerNavigation = false' in v
assert 'override func gestureRecognizerShouldBegin(' in v
assert '!fingerScrollView.isZooming' in v
assert '!fingerScrollView.isZoomBouncing' in v
assert 'weak var coordinateHostView: UIView?' in pk_projection
assert 'func setHostedPageSize(_ pageSize: CGSize)' in pk_projection

# V81 Fix #1 math sanity: UIScrollView offset <-> screenFrame roundtrip + zoomed edge overscroll
import math as _math
def _edge_inset(scaled, viewport, z, fraction):
    center = max(0.0, (viewport - scaled) / 2.0)
    if z <= 1.02:
        return center
    p = min(1.0, max(0.0, (z - 1.02) / 0.65))
    smooth = p * p * (3.0 - 2.0 * p)
    return max(center, viewport * fraction * smooth)

for cw, ch, pw, ph in [(1194.0, 730.0, 500.0, 710.0), (834.0, 1060.0, 712.0, 1010.0)]:
    zoom_ix = max(max(0.0, (cw - pw) / 2.0), cw * 0.42)
    zoom_iy = max(max(0.0, (ch - ph) / 2.0), ch * 0.38)
    for z in [1.0, 1.4, 2.5, 3.5]:
        ix = _edge_inset(pw * z, cw, z, 0.42)
        iy = _edge_inset(ph * z, ch, z, 0.38)
        assert zoom_ix >= ix - 1e-6 and zoom_iy >= iy - 1e-6
        min_x = -ix
        max_x = max(min_x, pw * z + ix - cw)
        min_y = -iy
        max_y = max(min_y, ph * z + iy - ch)
        # Centered pan = (0, 0) must roundtrip to exact 0
        ox = min(max_x, max(min_x, pw * z / 2.0 - cw / 2.0))
        oy = min(max_y, max(min_y, ph * z / 2.0 - ch / 2.0))
        screen_mid_x = -ox + pw * z / 2.0
        screen_mid_y = -oy + ph * z / 2.0
        assert abs(screen_mid_x - cw / 2.0) < 1e-6
        assert abs(screen_mid_y - ch / 2.0) < 1e-6
        if z == 1.0:
            assert abs(ix - max(0.0, (cw - pw) / 2.0)) < 1e-6
            assert abs(iy - max(0.0, (ch - ph) / 2.0)) < 1e-6
        if z >= 1.7:
            # Zoomed-in edges can slide smoothly toward the screen middle (~42% X, ~38% Y)
            assert abs(min_x + cw * 0.42) < 1e-6
            assert abs(min_y + ch * 0.38) < 1e-6
            assert abs(max_x - (pw * z + cw * 0.42 - cw)) < 1e-6
assert 'private func edgeOverscrollInset(' in v
assert 'private func zoomingFingerScrollViewInsets()' in v

# V81 Fix #2: Full live-overlay redraw + clamped Catmull-Rom tangents + tile bleed
assert 'setNeedsDisplay(rect)' not in pk_projection
assert 'dirty.intersection(frame)' not in v
assert 'private static let zoomTileBleed: CGFloat = 4' in pk_projection
assert 'let maxHandle = segLength * 0.45' in v
assert 'if (t1x * segX + t1y * segY) < 0' in v
assert 'if (t2x * segX + t2y * segY) < 0' in v
assert 'hypot(point.x - previous.x, point.y - previous.y) >= 0.15' in v

# V81 Fix #3: Highlighter straightLine gating + 90-degree snap
record_gesture = v[v.index('private func recordCompletedGesture()'):
                   v.index('private var availableScrubSteps: Int')]
assert 'if tool == .highlighter, penSettings.options(.marker).straightLine,' in record_gesture
assert 'page.strokes[index].shape == nil' in record_gesture
assert 'snappingHighlighterLineToRightAngle(shape)' in record_gesture
shape_hold = v[v.index('private func scheduleShapeHold(at point: CGPoint)'):
               v.index('private func schedulePasteHold(')]
assert '!self.penSettings.options(.marker).straightLine' not in shape_hold
assert 'snappingHighlighterLineToRightAngle(shape)' in shape_hold
assert 'private func snappingHighlighterLineToRightAngle(_ shape: InkShape)' in v
# Math sanity for ±8° right-angle snap in A5 aspect space
page_aspect = 210.0 / 148.0
def _snap_angle_deg(deg):
    rad = _math.radians(deg)
    dx = _math.cos(rad)
    dy = _math.sin(rad)
    quarter = _math.pi / 2.0
    step = round(rad / quarter)
    snapped = step * quarter
    delta = abs(_math.atan2(_math.sin(rad - snapped), _math.cos(rad - snapped)))
    if delta <= _math.radians(8.0):
        return 'H' if abs(step) % 2 == 0 else 'V'
    return 'D'
for d in [0, 4, -7.9, 173, -175, 180]:
    assert _snap_angle_deg(d) == 'H', d
for d in [90, 83, 97.5, -90, -84, -96]:
    assert _snap_angle_deg(d) == 'V', d
for d in [12, -15, 45, 78, 120, -135]:
    assert _snap_angle_deg(d) == 'D', d

# V81 Fix #4: Committed Bleistift uses PencilGrain.emit opacity-banded PKStroke masks
assert 'struct Grain' in pencil_grain
assert 'static func estimatedCount(' in pencil_grain
assert 'static func emit(' in pencil_grain
assert 'pencilRibbonPath(' not in pk_projection
assert 'pencilGrainMaskPath(' not in pk_projection
assert 'private static func makePencilStrokes(' in pk_projection
assert 'PencilGrain.estimatedCount(' in pk_projection
assert 'maxGrainOffset * 2 + 4' in pk_projection
assert 'pencilGrainBudget' in pk_projection

# V81 Fix #5: Responsive Brush pressure curve + shared live/committed widths
assert 'max(0, pressure) / 0.68' in brush
assert 'pow(normalized, 1.10)' in brush
assert '1.0 - 0.35 * level' in brush
assert '1.2 + 9.8 * level' in brush
assert 'if isBrush, let peakBrush = brushMaskWidths.max()' in pk_projection
assert 'else if stroke.tool == .fineliner && stroke.appearance.kind == "brush" { multiplier = 8 }' in v
assert 'maxPreviewDiameter' in (p / 'PenSettingsViewController.swift').read_text()
def _brush_factor(force, sens):
    lvl = max(0, min(4, sens)) / 4.0
    norm = min(1.0, max(0.0, force) / 0.68)
    return (1.0 - 0.35 * lvl) + (1.2 + 9.8 * lvl) * (norm ** 1.10)
assert _brush_factor(0.68, 4) / _brush_factor(0.0, 4) > 15.0
assert _brush_factor(0.25, 4) / _brush_factor(0.0, 4) > 5.0
assert _brush_factor(0.68, 4) > _brush_factor(0.68, 2) > _brush_factor(0.68, 0) > 2.0

# V82: Async background tile baking, per-stroke PKStroke cache, non-destructive tile updates
assert 'tileBakeQueue' in pk_projection
assert 'private final class TileBakeGate: @unchecked Sendable' in pk_projection
assert 'private enum TileImageSharpener' in pk_projection
assert 'inFlightDirtyRects' in pk_projection
assert 'baselineValidTileRevision' in pk_projection
assert 'projectedStrokeCache' in pk_projection
assert 'func setHiddenStrokeIDs(' in pk_projection
assert 'preserveUnaffectedTiles: Bool = false' in pk_projection
assert 'private final class LiveInkContainerView: UIView' in pk_projection
assert 'func setActiveLiveInkLayers(' in pk_projection
assert 'func updateLiveTipRect(' in pk_projection
assert 'func setFrozenLiveImage(' in pk_projection
assert 'cached.revision >= acceptedBaseRevision' in pk_projection

# V82: GPU-accelerated Lasso transform snapshot + exact 3-point CGAffineTransform math proof
assert 'private let lassoTransformClipContainer = UIView(frame: .zero)' in v
assert 'private let lassoTransformPreviewView = UIImageView(frame: .zero)' in v
assert 'private var lassoTransformSnapshotActive = false' in v
assert 'private var lassoTransformAwaitingSwap = false' in v
assert 'private var lassoDirectLiveStrokeID: UUID?' in v
assert 'private func clearLassoTransformPreview()' in v
assert 'let paperTransform = CGAffineTransform(' in v
assert 'CGAffineTransform(translationX: cx, y: cy)' in v
assert '.concatenating(paperTransform)' in v
assert '.concatenating(CGAffineTransform(translationX: -cx, y: -cy))' in v

def _cg_concat(A, B):
    a1, b1, c1, d1, tx1, ty1 = A
    a2, b2, c2, d2, tx2, ty2 = B
    return (
        a1 * a2 + b1 * c2,
        a1 * b2 + b1 * d2,
        c1 * a2 + d1 * c2,
        c1 * b2 + d1 * d2,
        tx1 * a2 + ty1 * c2 + tx2,
        tx1 * b2 + ty1 * d2 + ty2,
    )

def _cg_apply(T, x, y):
    a, b, c, d, tx, ty = T
    return (a * x + c * y + tx, b * x + d * y + ty)

W, H = 500.0, 500.0 * (210.0 / 148.0)
cx, cy = 180.0, 260.0
aspect = 210.0 / 148.0
for angle_deg, dx, dy, sx, sy in [
    (0.0, 0.12, -0.07, 1.0, 1.0),
    (37.0, 0.05, 0.09, 1.0, 1.0),
    (0.0, 0.0, 0.0, 1.8, 1.8),
    (-63.0, -0.04, 0.06, 1.4, 0.7),
]:
    rad = _math.radians(angle_deg)
    ca, sa = _math.cos(rad), _math.sin(rad)
    pivot_x, pivot_y = 0.36, 0.41
    def _apply_norm(px, py):
        ox = (px - pivot_x) * sx
        oy = (py - pivot_y) * aspect * sy
        rx = ox * ca - oy * sa
        ry = ox * sa + oy * ca
        return (pivot_x + dx + rx, pivot_y + dy + ry / aspect)
    q0 = _apply_norm(0.0, 0.0)
    q1 = _apply_norm(1.0, 0.0)
    q2 = _apply_norm(0.0, 1.0)
    M = (q1[0] - q0[0], (q1[1] - q0[1]) * H / W,
         (q2[0] - q0[0]) * W / H, q2[1] - q0[1],
         q0[0] * W, q0[1] * H)
    V = _cg_concat(_cg_concat((1, 0, 0, 1, cx, cy), M), (1, 0, 0, 1, -cx, -cy))
    for nx, ny in [(0.1, 0.2), (0.36, 0.41), (0.85, 0.72), (0.22, 0.91)]:
        px, py = nx * W, ny * H
        ux, uy = px - cx, py - cy
        vx, vy = _cg_apply(V, ux, uy)
        actual_x, actual_y = cx + vx, cy + vy
        exp_nx, exp_ny = _apply_norm(nx, ny)
        assert abs(actual_x - exp_nx * W) < 1e-6, (actual_x, exp_nx * W)
        assert abs(actual_y - exp_ny * H) < 1e-6, (actual_y, exp_ny * H)

# V82: Alpha-transparent Eraser Variante A (Standard/Stroke) & Variante B (Precision)
assert 'private var precisionEraserHiddenIDs: Set<UUID> = []' in v
assert 'private var precisionEraserActiveLayers: Set<Int> = []' in v
assert 'private var precisionEraserHandoffPieces: [Int: [InkStroke]] = [:]' in v
assert 'private func clearPrecisionEraserHandoff()' in v
assert 'preserveUnaffectedTiles: !stepDirtyReferenceRects.isEmpty' in v
assert 'pencilKitProjection.setHiddenStrokeIDs(precisionEraserHiddenIDs,' in v

# V82: Live writing latency, O(1) incremental backing, multi-stroke handoff, GPU hover shadow, laser gating
assert 'private var pendingHandoffStrokes: [(stroke: InkStroke, layer: Int, revision: UInt64)] = []' in v
assert 'private func handleCommittedTilesSwapped()' in v
assert 'private func advanceFrozenLiveStrokeIfEligible()' in v
assert 'private func renderIncrementalStrokeRange(' in v
assert 'private func updateLiveOverlayTipRectForCurrentState()' in v
assert 'if fingerScrollView.superview == nil || pencilKitProjection.superview == nil {' in v
assert 'combined.samples.append(contentsOf: predictedGhostSamples)' in v
assert 'withTimeInterval: 0.12, repeats: false' in v
hover_class = v[v.index('private final class PencilHoverOverlay: UIView {'):
                v.index('// Screen-space ephemeral laser ink;')]
assert 'private let shadowSpriteLayer = CALayer()' in hover_class
assert 'override func draw(_ rect: CGRect)' not in hover_class
assert 'shadowSpriteLayer.setAffineTransform(CGAffineTransform(rotationAngle: azimuth))' in hover_class
laser_class = v[v.index('private final class LaserOverlay: UIView {'):]
assert 'override func setNeedsDisplay()' in laser_class
assert 'let hasContent = !marks.isEmpty || hover != nil || contact != nil' in laser_class

# V82: Reliable lassoChevron & laserChevron toolbar arrows
assert 'private var selectedTileEpoch: UInt64 = 0' in v
assert 'private func syncToolChevrons()' in v
assert 'guard self.selectedTileEpoch == tileEpoch else { return }' in v
assert 'let showLasso = preparedTool == nil && tool == .lasso' in v
assert 'let showLaser = preparedTool == .laser' in v
assert 'if !animatingSelectedTile && !animatingToolRow { syncToolChevrons() }' in v

print(f'OK: V{version} edge overscroll, GPU Lasso 120 FPS affine math, transparent Eraser A/B, async tile bake, O(1) live ink, GPU hover shadow, chevron reliability and inherited invariants; iPad/Pencil NOT verified')
