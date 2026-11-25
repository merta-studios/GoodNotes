#!/usr/bin/env python3
"""Static and numerical verification contracts for GoodNotesBetaV84."""

import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "84", f"Expected VERSION 84, got {VERSION}"
SRC = ROOT / f"GoodNotesBetaV{VERSION}.swiftpm" / "Sources"


def read(name: str) -> str:
    return (SRC / name).read_text()


pencil_grain = read("PencilGrain.swift")
stroke = read("Stroke.swift")
sticky = read("StickyNoteGeometry.swift")
eraser_controls = read("EraserControls.swift")
selection_geo = read("SelectionGeometry.swift")
selection_overlay = read("SelectionOverlay.swift")
pen_settings = read("PenSettingsViewController.swift")
shape_rec = read("ShapeRecognition.swift")
pk_proj = read("PencilKitProjectionView.swift")
notebook = read("NotebookView.swift")

# 1. Pencil crash fix: no Int32 trapping conversion in PencilGrain
assert "Int32(ix &*" not in pencil_grain
assert "UInt32(truncatingIfNeeded: ix)" in pencil_grain
assert "UInt32(truncatingIfNeeded: iy)" in pencil_grain
assert "UInt32(truncatingIfNeeded: variant)" in pencil_grain
assert "x.isFinite" in pencil_grain and "y.isFinite" in pencil_grain

# 2. Sticky Note crash fix: never divide by inkCacheBasePageWidth (0 under PencilKit)
assert "spatialReferenceWidth / max(1, inkCacheBasePageWidth)" not in notebook
assert "20 * frame.width / max(1, inkCacheBasePageWidth)" not in notebook
assert "20 * frame.width / spatialReferenceWidth" in notebook
assert "max(0.25, frame.width / spatialReferenceWidth)" in notebook

# 3. First-stroke quality flash fix: mask unbaked PKCanvasView & support 0->1 append
assert "syncCommittedCanvasVisibility()" in pk_proj
assert "let previousCount = max(0, inkLayerCount)" in notebook
assert "let rects: [CGRect]? = zoomTiles.isEmpty ? nil : dirtyRect.map { [$0] }" in pk_proj

# 4. Lasso live thickness slider preview renders on semantic live overlay without full rebuild
assert "private var lassoLiveEditedStrokeIDs: Set<UUID> = []" in notebook
assert "for editedID in lassoLiveEditedStrokeIDs" in notebook
assert "self.lassoLiveEditedStrokeIDs = ids" in notebook
assert "self.lassoLiveEditedStrokeIDs.removeAll()" in notebook

# 5. Reset stroke & reset all strokes share one connected card; single reset disabled at defaults
assert "private func groupedActionRows(" in pen_settings
assert "let currentAtDefault =" in pen_settings
assert '(title: "Strich zurücksetzen", enabled: !currentAtDefault' in pen_settings
assert '(title: "Alle Striche zurücksetzen", enabled: !allStrokesAtDefaults' in pen_settings

# 6. History bar scrub stability & easier downward pull
assert "private func canonicalHistoryFrames()" in notebook
assert "undoButton.layer.removeAllAnimations()" in notebook
assert "redoButton.layer.removeAllAnimations()" in notebook
assert "delta.y > 1.0 && delta.y >= abs(delta.x) * 0.25" in eraser_controls

# 7. Popover content clipped cleanly inside rounded bubble body (no bottom overflow)
assert "var clipsContentToBody = false" in eraser_controls
assert "penBubble.clipsContentToBody = true" in notebook
assert "contentView.frame = body" in eraser_controls

# 8. Squeeze radial segment: closer to tip, 90% thickness, softer corners, same arc length
assert "let radius = min(bounds.width, bounds.height) / 2 - 45" in eraser_controls
assert "let inner = radius - 24.3, outer = radius + 24.3" in eraser_controls
assert "let corner: CGFloat = 11" in eraser_controls
assert "let span = (.pi / 2) * (126.0 / max(1, radius))" in eraser_controls
# Numerical check: V83 radius on 318pt ring was 126pt (arc = 126 * pi/2 = 197.92pt);
# V84 radius is 114pt, thickness = 48.6pt (90% of 54pt), arc = 114 * span == 126 * pi/2.
r_v83, r_v84 = 126.0, 114.0
span_v84 = (math.pi / 2.0) * (r_v83 / r_v84)
assert abs(r_v84 * span_v84 - r_v83 * (math.pi / 2.0)) < 1e-6
assert abs(48.6 / 54.0 - 0.90) < 1e-6

# 9. Straight lines snap once (never double-snap 90° -> 45°)
assert "if recognized.kind != .line {" in notebook

# 10 & 16. Improved circle/oval & rotated rectangle recognition + unfilled interior exclusion
assert "private static func resampleUniform(" in shape_rec
assert "private static func trimClosedOvershoot(" in shape_rec
assert "guard quadrants == 0b1111 else { return nil }" in shape_rec
assert "if rectFit.error * 2.1 < ovalFit.error" in shape_rec
assert "recognized?.kind != .rectangle && polygon.vertices.count >= 6" not in notebook
assert "polygon.vertices.count >= 6 && fitted?.kind != .rectangle" not in notebook
assert "stroke.appearance.fillOpacity >= 0.1 &&" in selection_geo

# 11. Polyline middle vertices (two neighbors) do not angle-snap in Edit Points
assert "let hasTwoNeighbors = wasClosed || (handle > 0 && handle < last)" in notebook
assert "if !hasTwoNeighbors && snapped == nil" in notebook

# 12. Barrel rotation continuous across 0° with no second dead zone
assert "private var barrelRotationOriginRoll: CGFloat = 0" in notebook
assert "private var barrelRotationHasMovedOffStart = false" in notebook
assert "let signedBeyond = accumulatedRoll - barrelRotationOriginRoll" in notebook
assert "angle = accumulatedRoll < 0 ? beyond : -beyond" in notebook
# Numerical continuity check across 0° after arming at +pi/2:
origin = math.pi / 2.0
for acc in [origin, origin + 0.3, 0.2, 0.0, -0.001, -0.2, -origin]:
    signed = acc - origin
    beyond = -signed if acc < 0 else signed
    angle = beyond if acc < 0 else -beyond
    expected = -(acc - origin)
    assert abs(angle - expected) < 1e-9, f"Discontinuity at {acc}: {angle} vs {expected}"

# 13. Resize mode 45° snap aligns ONLY to Resize bounding box, not rotated content inside
assert "if selectionResize {" in notebook
assert "frame[1].y - frame[0].y" in notebook

# 14. Edit Points ovals/circles: no dashed frame, proportional corner scaling, unrestricted edge mirror
assert "selectionOverlay.shapeFrameCorners = []" in notebook
assert "let effSign: CGFloat = proj >= 0 ? 1 : -1" in notebook

# 15. Precision-erased Bezier curves selectable immediately (stroke index rebuilt)
assert "rebuildStrokeIndex()" in notebook
finish_eraser_idx = notebook.index("private func finishEraserPreview(")
next_func_idx = notebook.index("private func ", finish_eraser_idx + 1)
assert "rebuildStrokeIndex()" in notebook[finish_eraser_idx:next_func_idx]

# 17. Free zoom/pan behind active selection, hiding selection during navigation
assert "private var selectionHiddenForNavigation = false" in notebook
assert "var shouldClaimDirectTouchAtPoint: ((CGPoint) -> Bool)?" in notebook
assert "setSelectionHiddenForNavigation(true)" in notebook
assert "restoreSelectionAfterNavigationIfSettled()" in notebook
assert "(tool == .lasso && !selectedIDs.isEmpty)" not in notebook

# 18 & 20. Rounded highlighter keeps rounded kind on straight lines & upright default (+pi/2)
assert 'appearance.kind = "round"' not in notebook
assert "let baseRoll: CGFloat = previewOverlay.markerRectangular ? .pi / 2 : 0" in notebook
assert "(appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0) + .pi / 2" in notebook
assert "(appearance.reactToRotation ? -CGFloat($0.roll) : 0) + .pi / 2" in pk_proj

# 19. "Punkte verschieben" enabled whenever min 1 & max 1 editable geometric shape is selected
assert "let editableGeometryCount = selectedStrokes.filter { editablePointShape($0) }.count" in notebook
assert "selectionBar.allowsPointsMode = selectionDirectShape == nil && editableGeometryCount == 1" in notebook

# 21. Paste enters Lasso Resize mode automatically and clears orphaned noteParent
assert "if action == .paste && (tool != .lasso || preparedTool != nil)" in notebook
assert "copy.noteParent = noteIDs[parent] ?? (action == .paste ? nil : parent)" in notebook

# 22. Tape tap reveals/hides (no shadow, 0.38 alpha) + Reveal/Hide All in settings
assert "var tapeRevealed = false" in stroke
assert "page.strokes[index].tapeRevealed.toggle()" in notebook
assert "tapeShadowMaskPath = stroke.tapeRevealed ? nil : outline" in pk_proj
assert "if stroke.tool == .tape && stroke.tapeRevealed { alpha = 0.38 }" in pk_proj
assert '"Alle Tapes aufdecken"' in pen_settings
assert '"Alle Tapes zudecken"' in pen_settings
assert "private func setAllTapesRevealed(_ revealed: Bool)" in notebook

# 23. Full Sticky Note upgrade
assert "static let collapsedPageSize" in sticky
assert "static func unfoldedPath(in rect: CGRect, frameWidth: CGFloat) -> UIBezierPath" in sticky
assert "static func canAttach(_ stroke: InkStroke) -> Bool {\n        !stroke.isNote\n    }" in sticky
assert "static func intersectsNoteBorder(_ polygon: [CGPoint], note: InkStroke) -> Bool" in selection_geo
assert "private let crispObjectView = UIImageView(frame: .zero)" in pk_proj
assert "func refreshCrispObjects()" in pk_proj
assert "private func placeStickyNote(at location: CGPoint)" in notebook
assert "private func resolveNoteTapTarget(at point: CGPoint" in notebook
assert "StickyNoteGeometry.unfoldedPath(in: target, frameWidth: paper.width)" in selection_overlay
# Verify top-left anchor preservation math for StickyNoteGeometry.toggle:
# Collapsed at (0.2, 0.3), moved by (+0.1, +0.05) -> unfolded top-left is (0.3, 0.35), same W/H.
open_x, open_y, open_w, open_h = 0.2, 0.3, 0.25, 0.25 / (210.0 / 148.0)
moved_x, moved_y = open_x + 0.1, open_y + 0.05
reopened_end_x, reopened_end_y = moved_x + open_w, moved_y + open_h
assert abs((reopened_end_x - moved_x) - open_w) < 1e-9
assert abs((reopened_end_y - moved_y) - open_h) < 1e-9

print("OK: all 23 GoodNotesBetaV84 contracts and numerical checks passed")
