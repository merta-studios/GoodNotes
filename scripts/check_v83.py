"""V83 source regression & math checks (not a runtime iPad/Pencil test)."""
from math import cos, sin, pi, hypot
from pathlib import Path

root = Path(__file__).resolve().parents[1]
version = (root / 'VERSION').read_text().strip()
assert version == '83', f"Expected VERSION 83, got {version}"
p = root / f'GoodNotesBetaV{version}.swiftpm/Sources'

v = (p / 'NotebookView.swift').read_text()
pk = (p / 'PencilKitProjectionView.swift').read_text()
grain = (p / 'PencilGrain.swift').read_text()
stroke = (p / 'Stroke.swift').read_text()
recog = (p / 'ShapeRecognition.swift').read_text()
prefs = (p / 'PenPreferences.swift').read_text()
settings = (p / 'PenSettingsViewController.swift').read_text()
dock = (p / 'PenDockView.swift').read_text()
eraser = (p / 'EraserControls.swift').read_text()
sel_ctrl = (p / 'SelectionControls.swift').read_text()
sel_list = (p / 'SelectionListViewController.swift').read_text()
sel_geo = (p / 'SelectionGeometry.swift').read_text()
sel_ov = (p / 'SelectionOverlay.swift').read_text()

# 1. Local tile diffs for Undo/Redo/Scrub & Lasso edits (no full-page rebuild).
assert 'private func referenceDirtyRects(from before: [InkStroke], to after: [InkStroke]) -> [CGRect]' in v
assert 'private func syncPencilKitDiff(from before: [InkStroke], to after: [InkStroke]) -> Bool' in v
assert 'preserveUnaffectedTiles: true' in v
assert 'if !syncPencilKitDiff(from: before, to: page.strokes)' in v
assert 'if !syncPencilKitDiff(from: previousPage, to: page.strokes)' in v
assert 'if !self.syncPencilKitDiff(from: previous, to: self.page.strokes)' in v
rebake = v[v.index('private func rebakeInkRegion('):v.index('private func performUndo(')]
assert 'let refSize = PencilKitProjectionView.referenceSize' in rebake
assert 'dirtyRects: [refRegion]' in rebake

# 2. Laser pointer: starts on unobstructed paper, sweeps full screen behind bars.
assert 'insertSubview(laserOverlay, belowSubview: floatingBar)' in v
assert 'laserOverlay.layer.zPosition = 1000' not in v
laser_cls = v[v.index('private final class LaserOverlay: UIView'):]
assert 'ctx.clip(to: bounds)' in laser_cls
assert 'let visiblePaper = contentRect.intersection(bounds)' not in laser_cls
append_laser = v[v.index('private func appendLaserLine('):v.index('private func endLaserLine(')]
assert 'guard laserPositionIsAllowed(point) else' not in append_laser

# 3. Colored Pencil (Bleistift): cached paper-tooth masks + native PKInk(.pencil).
assert 'private static let maskResolution = 64' in grain
assert 'static func pressureStrength(' in grain
assert 'pow(Double(clamped), 1.85)' in grain
assert 'static func tiltAmount(' in grain
assert 'static func stampStep(' in grain
assert 'ctx.clip(to: rect, mask: mask)' in grain
assert 'PKInk(.pencil, color: PenPalette.color(appearance.color))' in pk
assert 'pencilGrainBudget' not in pk
assert 'PencilGrain.pressureStrength(' in pk
assert 'PencilGrain.tiltAmount(' in pk
# Pencil has no Draw & Hold, Align, or Fill in defaults/decode/settings UI.
assert 'if family == .pencil {' in prefs
assert 'drawAndHold = false\n            alignShapes = false\n            fill = false\n            fillOpacity = 0' in prefs
assert 'else if family == .marker {' in prefs
assert 'alignShapes = false\n            fill = false\n            fillOpacity = 0' in prefs
pencil_settings = settings[settings.index('} else if family == .pencil {'):
                           settings.index('} else if family == .tape {')]
assert 'Zeichnen und Halten' not in pencil_settings
assert 'An anderen Formen ausrichten' not in pencil_settings
assert 'fillControls' not in pencil_settings
marker_settings = settings[settings.index('} else if family == .marker {'):
                           settings.index('} else if family == .pencil {')]
assert 'An anderen Formen ausrichten' not in marker_settings
assert 'fillControls' not in marker_settings

# 4. Undo/Redo enlarged hit targets + unified HistoryBarView scrubbing.
assert 'private let historyBar = HistoryBarView()' in v
assert 'private final class HistoryBarView: UIView' in v
assert 'bounds.insetBy(dx: -8, dy: -8).contains(point)' in v
assert 'let historyWidth = 2 * barHeight' in v
assert 'let historyButtonWidth: CGFloat = 44' in v
assert 'let historyButtonHeight: CGFloat = 42' in v
assert 'historyBar.addGestureRecognizer(scrub)' in v
assert 'gesture.initialLocationInView.x >= historyBar.bounds.midX' in v
assert 'private(set) var initialLocationInView: CGPoint = .zero' in eraser
assert 'delta.y > 1.5 && delta.y >= abs(delta.x) * 0.35' in eraser

# 5. Bar 3 swatch reorder dismisses open windows; TouchBlockingBarView blocks empty margins.
assert 'private let floatingBar = TouchBlockingBarView()' in v
assert 'private final class TouchBlockingBarView: UIView' in v
reorder_block = v[v.index('penDock.onReorder ='):v.index('penDock.onReorderEnd =')]
assert 'self.closePenPanel(animated: true)' in reorder_block
assert 'self.closePopover(animated: true)' in reorder_block

# 6. Eraser Auto-Deselect restores ANY prior tool (incl. Lasso & Prepared tools).
assert 'private enum PreviousToolBeforeEraser: Equatable' in v
assert 'previousToolBeforeEraser = .prepared(prevPrepared)' in v
assert 'previousToolBeforeEraser = .drawing(tool)' in v
assert 'switch previousToolBeforeEraser {' in v

# 7. 2x Stabilization (50% new == 100% old, 100% new == 2x old) synced with frozen lockTail.
assert 'private func effectiveStabilization(for stroke: InkStroke) -> Int' in v
assert 'private func stabilizationRadius(for amount: Int) -> Int' in v
assert 'let effective = amount * 2' in v
assert 'return min(24, 12 + (effective - 100) * 12 / 100)' in v
# Verify exact stabilization radius math:
def stab_radius(amount):
    if amount <= 0:
        return 0
    eff = amount * 2
    if eff <= 100:
        return min(12, 3 + eff // 10)
    return min(24, 12 + (eff - 100) * 12 // 100)
assert stab_radius(0) == 0
assert stab_radius(50) == 12
assert stab_radius(100) == 24

# 8. Tape thickness preview grows wider up to 27pt as height scales down above 8mm.
assert 'let scale = millimeters <= 8 ? CGFloat(1) : max(0.58, 8 / millimeters)' in dock
assert 'let ovalWidth = min(27.0, widthAtEight + growth * 6.0)' in dock
assert 'let ovalHeight = max(1.8, heightAtEight * scale)' in dock

# 9. Zoom-independent 3-size Eraser (1.25x ring diameters: 35 / 62.5 / 100 pt).
assert 'private let eraserScreenDiameters: [CGFloat] = [35, 62.5, 100]' in v
assert 'eraserScreenDiameters[eraserSizeIndex] * 0.5 * eraserMode.radiusFactor' in v
assert 'eraserRadius / max(1, pageFrame.width)' in v

# 10. Red "Alle Striche zurücksetzen" button below "Strich zurücksetzen" with confirmation.
assert '"Alle Striche zurücksetzen"' in settings
assert 'allStrokesAtDefaults' in settings
assert 'self.confirm("Alle Striche zurücksetzen")' in settings
assert 'UIAlertController(' in settings

# 11 & 12. Scrollable Lasso Bar, unified screen-edge placement, mutually exclusive BubbleHostedPanel popovers.
assert 'private let scrollView = UIScrollView()' in sel_ctrl
assert 'override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}' in sel_ctrl
assert 'final class SelectionListViewController: UIViewController, BubbleHostedPanel' in sel_list
assert 'struct Entry' in sel_list
assert 'let enabled: Bool' in sel_list
assert 'showPenPanel(panel, from: menuButton ?? selectionBar, forSelection: true)' in v
assert 'if penPanel is SelectionListViewController {' in v
assert 'if penPanel is PenPaletteViewController ||' in v
assert 'let barWidth = min(selectionBar.preferredWidth, safeWidth)' in v
assert 'let spaceAbove = boxTop - safeTop' in v
assert 'let spaceBelow = safeBottom - boxBottom' in v

# 13. Strict 3 Selection Modes + stroke-width-aware Lasso & exact-ink / closed-interior hit-testing.
assert 'static func paintedHalfWidth(for stroke: InkStroke) -> CGFloat' in sel_geo
assert 'static func isClosedShape(_ stroke: InkStroke) -> Bool' in sel_geo
assert 'static func containsShapeInterior(_ point: CGPoint, stroke: InkStroke) -> Bool' in sel_geo
assert 'static func hitEditableShape(_ point: CGPoint, strokes: [InkStroke], radius: CGFloat) -> UUID?' in sel_geo
assert 'distanceToPolygonBoundary(p, polygon: polygon) <= halfWidth' in sel_geo

# 14. Highlighter: no fill/opacity, Draw&Hold + Straight Line produce editable 90°-snapping lines only.
assert 'if self.page.strokes[index].tool == .highlighter {' in v
assert 'self.snappingHighlighterLineToRightAngle(' in v
assert 'let threshold: CGFloat = 9 * .pi / 180' in v

# 15, 16, 17. Geometric shapes: rotated ellipse, PCA oval, 90° post-hold snap, *-only snapping,
# 45° Edit Points drag, world-angle roll snap, 8-handle rect/oval/circle editing, precision-erase degradation.
assert 'var rotation: CGFloat = 0' in stroke
assert 'var supportsShapeSnapping: Bool' in stroke
assert 'var mergesIntoPolyline: Bool' in stroke
assert 'func frameCorners() -> [CGPoint]?' in stroke
assert 'func editHandles() -> [CGPoint]' in stroke
assert 'func worldRotationAngle() -> CGFloat?' in stroke
assert 'private static func degradedShapes(' in stroke
assert 'private static func fitOrientedOval(' in recog
assert 'static func snapRightAngles(_ shape: InkShape,' in recog
assert 'var shapeFrameCorners: [CGPoint] = []' in sel_ov
assert 'if directShape && !resizeMode && shapeFrameCorners.count == 4' in sel_ov
assert 'selectionOverlay.shapeHandles = stroke.shape?.editHandles()' in v
assert 'if let shapeAngle = transformPrimarySource?.shape?.worldRotationAngle()' in v
assert 'return SelectionGeometry.rotated(moved, around: pivot, angle: angle)' in v
assert 'ShapeRecognition.snapRightAngles(' in v

# Verify rotated ellipse math consistency (angle 30°, rx=0.2, ry=0.1, 4 cardinal points).
rot = pi / 6
rx, ry = 0.2, 0.1
aspect = 210.0 / 148.0
cx, cy = 0.5, 0.5
pts = []
for i in range(4):
    t = i * pi / 2
    lu, lv = rx * cos(t), ry * sin(t)
    dx = lu * cos(rot) - lv * sin(rot)
    dy = lu * sin(rot) + lv * cos(rot)
    pts.append((cx + dx, cy + dy / aspect))
# Opposite cardinal points have exact distance 2*rx and 2*ry in physical space.
assert abs(hypot(pts[0][0] - pts[2][0], (pts[0][1] - pts[2][1]) * aspect) - 2 * rx) < 1e-10
assert abs(hypot(pts[1][0] - pts[3][0], (pts[1][1] - pts[3][1]) * aspect) - 2 * ry) < 1e-10

print("OK: V83 source regression & geometry contracts passed")
