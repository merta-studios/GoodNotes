"""Dependency-free source and formula regression checks, not benchmarks.

The small formula cases compare the old any-sample-from-first predicate with
its max-distance-from-first form for representative A5 page coordinates. They
do not establish UIKit behavior, all coordinate parity, or device performance.
Run from the repository root: python3 scripts/check_performance.py
"""
from math import hypot
from pathlib import Path

root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
sources = root / f"GoodNotesBetaV{version}.swiftpm/Sources"
source = (sources / "NotebookView.swift").read_text()
tape_source = (sources / "TapeNib.swift").read_text()
marker_source = (sources / "MarkerNib.swift").read_text()

# P2 source-shape checks: the smoother reuses a tail buffer and retains its
# current weights. This does not measure actual allocation or timing changes.
assert "private var stabilizeScratch: [StrokeSample] = []" in source
assert "stabilizeScratch.removeAll(keepingCapacity: true)" in source
assert "stabilizeScratch.reserveCapacity(count - first)" in source
assert "stabilizeScratch.append(contentsOf: liveRawSamples[first..<count])" in source
assert "Array(liveRawSamples[first..<count])" not in source
assert "let firstWeight = Double(amount) / 100 * 0.85" in source
assert "let secondWeight = 0.10 + Double(amount) * 0.004" in source
assert "stabilizeScratch[index - first].x +=" in source
assert "stabilizeScratch[index - first].y +=" in source
assert "stabilizeScratch[neighbor - first].x * weight" in source
assert "stabilizeScratch[neighbor - first].y * weight" in source

# S1 source-shape checks for dirty-rect drawing, live-tail invalidation,
# and the Debug-only timing HUD. These do not establish visual parity.
def method_body(start_signature, end_signature):
    start = source.index(start_signature)
    end = source.index(end_signature, start + len(start_signature))
    return source[start:end]

canvas_draw = method_body("override func draw(_ rect: CGRect)",
                          "private func drawCachedInk(")
assert "ctx.fill(rect)" in canvas_draw
assert "ctx.fill(bounds)" not in canvas_draw
assert "UIGraphicsImageRenderer" not in canvas_draw
assert "updateLaserVisibleRegion()" not in canvas_draw
assert "drawCachedInk(in: ctx, frame: frame, dirty: rect)" in canvas_draw
pinch = method_body("@objc private func handleCanvasPinch(", "override func touchesBegan(")
assert "updateLaserVisibleRegion()" in pinch
moved = method_body("override func touchesMoved(", "override func touchesEnded(")
assert moved.count("updateLaserVisibleRegion()") >= 2
spring = method_body("private func startSpring(", "@objc private func handleHover(")
assert spring.count("updateLaserVisibleRegion()") >= 2
assert "private func invalidateInk(_ rect: CGRect)" in source
assert "pendingInkRect.union(clipped)" in source
assert "private func invalidateInkTail()" in source
assert "invalidateInkTail()" in method_body("private func drawPencil(",
                                            "private func stabilizeCurrentStroke(")
assert "setNeedsDisplay()" not in method_body("private func drawPencil(",
                                               "private func stabilizeCurrentStroke(")
assert "setupPerfHUD()" in source and "private var drawTimes: [Double]" in source
assert "private var touchTimes: [Double]" in source
assert "private var commitTimes: [Double]" in source

# S2 source-shape checks: the draw path reads retained layers only; commits
# clip rasterization into a persistent context outside draw().
cached_draw = method_body("private func drawCachedInk(",
                          "    /// A small UIKit renderer supplies")
assert "UIGraphicsImageRenderer" not in cached_draw
assert "existing?.draw(in:)" not in cached_draw
assert "page.strokes.filter" not in cached_draw
assert "drawCachedLayerContents([layer], in: ctx, frame: frame, dirty: dirty," in cached_draw
commit = method_body("private func commitStrokeToCache(",
                     "private func orderedLayerStrokes(")
assert "bitmap.clip(to: dirty)" in commit
assert "makeInkLayer(size: size, scale: scale)" in commit
assert "renderInk(stroke, in: bitmap, frame: localFrame, preview: false)" in commit
assert "UIGraphicsImageRenderer" not in cached_draw
assert "commitStrokeToCache(stroke)" in method_body(
    "override func touchesEnded(", "override func touchesCancelled(")
assert "commitStrokeToCache(nil)" in source

# S2.5 keeps the retained renderer at extreme zoom by lowering only the cache
# raster scale; live strokes still use the screen-space drawing context.
cache_scale = method_body("private func cacheScale(for size: CGSize)",
                          "/// Incrementally paints one completed stroke")
assert "return min(displayScale, 4096 / maxDimension)" in cache_scale
assert "live ink remains" in cache_scale
assert "cacheScale(for: frame.size)" not in cached_draw
assert "max(frame.width, frame.height) * scale > 4096" not in cached_draw
assert "renderInk(current, in: ctx, frame: frame, preview: false)" in cached_draw
assert "let scale = cacheScale(for: size)" in commit
assert "max(size.width, size.height) * scale <= 4096" not in commit
assert "inkLayerScale == cacheScale(for: pageFrame.size)" in method_body(
    "private func rebuildInkLayers(", "private func cacheScale(")
assert "rasterSize: inkLayerSize" in cached_draw

# P14/P15/P16 source contracts: regional live edits use retained layers;
# viewport motion composes cached pixels; incremental index updates retain a
# rebuild fallback. These are static checks, not UIKit/runtime measurements.
viewport_draw = cached_draw
assert "let viewportMotion = recognizerPinching || fingers.count >= 2 || spring != nil" in viewport_draw
assert "drawCachedLayerContents(inkLayers, in: ctx, frame: frame, dirty: dirty" in viewport_draw
assert "inkRenderBoundThisFrame = 0" in viewport_draw
assert "selectionLive = transformTouch != nil" in viewport_draw
assert "drawTransformLiveInk(in: ctx, frame: frame, dirty: live)" in viewport_draw
assert "drawInk(in: ctx, frame: frame, includePredictedGhost: true,\n                        limitedTo: liveEditRegion)" in viewport_draw
transform_finish = method_body("private func finishSelectionTransform(",
                               "private func restoreSelectionBaseCache(")
transform_update = method_body("private func updateSelectionTransform(",
                               "private func joinFragmentsIfPossible(")
assert "Keep the stable page index untouched" in transform_update
assert "refreshStrokeIndex(for: transformInkIDs)" not in transform_update
assert "synchronizeStrokeIndex(from: before, changedIDs: historyEntry.changedIDs" in transform_finish
assert "rebuildStrokeIndex()" not in transform_finish
assert "rebuildInkLayers(rebuildIndex: false)" in method_body(
    "private func restoreSelectionBaseCache(", "private func commitSelectionMutation(")
assert "spatialGridCellsByID" in source
assert "private var indexedStrokesByID: [UUID: IndexedStroke]" in source
assert "private var layerBuckets: [[UUID]]" in source
assert "private var strokeChildrenByNote: [UUID: Set<UUID>]" in source
assert "strokeIndex: [UUID: Int]" not in source
assert "strokeIndicesByID: [UUID: [Int]]" not in source
assert "strokeLayerByIndex: [Int]" not in source
assert "private func refreshStrokeIndex(for identifiers: Set<UUID>,\n                                    using changedStrokes: [InkStroke])" in source
assert "private func synchronizeStrokeIndex(from before: [InkStroke]" in source
assert "private func appendStrokeAndIndex(_ stroke: InkStroke)" in source
assert "private func pageIndex(of id: UUID)" in source
assert "orderKeys(in target: [InkStroke], positions: Set<Int>" in source
selection_reconcile = method_body("private func reconcileSelectionAfterHistory()",
                                 "private func clearSelection()")
assert "indexedStrokesByID[$0] != nil" in selection_reconcile
assert "Set(page.strokes.map(\\.id))" not in selection_reconcile
assert "page.strokes += copies" in source
assert "synchronizeStrokeIndex(from: before, changedIDs: copiedIDs" in source
assert "refreshStrokeIndex(for: [updatedTape.id], using: [updatedTape])" in source
assert "for stroke in page.strokes {" in method_body("private func drawInk(in ctx:",
                                                    "private func noteFoldSize(")
assert "ensureSpatialGridCurrent()" in method_body("private func strokeIDs(near canvasRect:",
                                                  "private func ensureSpatialGridCurrent(")
assert "appendStrokeAndIndex(ink)" in method_body("override func touchesBegan(",
                                                   "override func touchesMoved(")
undo_path = method_body("private func performUndo(steps:", "@objc private func undoAction(")
assert "historyChangedRegion(from: 0, to: stepCount, redo: false)" in undo_path
assert "applyHistoryTransition(from: page.strokes, to: entry.before" in undo_path
redo_path = method_body("private func performRedo(steps:", "@objc private func redoAction(")
assert "historyChangedRegion(from: 0, to: stepCount, redo: true)" in redo_path
assert "applyHistoryTransition(from: page.strokes, to: entry.after" in redo_path
scrub_path = method_body("@objc private func scrubUndo(", "private func rebakeInkRegion(")
assert "applyHistoryScrub(from: previousCount, to: count" in scrub_path
assert "applyHistoryScrub(from: scrubCount, to: 0" in scrub_path
assert "historyChangedRegion(from: previousCount, to: count" in scrub_path
history_apply = method_body("private func applyHistoryTransition(",
                            "private func historyChangedRegion(")
assert "entry.changedBeforeIndices" in history_apply
assert "entry.changedAfterIndices" in history_apply
assert "historySourceIndices" in history_apply
assert "changedBeforeIndices" in source and "idOrderChanged" in source
assert "HistoryStrokeSplice" not in source
assert "spliceHint" not in source
assert "spatialGridStale = false" in method_body(
    "private func rebuildStrokeIndex()", "private func sampleBounds(")

debug_audit = method_body("private func auditStrokeCountIndependence()", "\n#endif")
assert "assert rows.count == 13" in debug_audit
for scenario in (
    "ordinary cached render", "eraser-limited render", "viewport cached composition",
    "selection base preparation", "selection regional live render", "scrub regional render",
    "regional cache rebake", "dirty spatial candidate query", "nearestShapeAnchor",
    "single-ID index refresh", "selection-ID index refresh",
    "append index plus cache commit", "history snapshot undo/redo sync",
):
    assert f'"{scenario}"' in debug_audit

# P3 safe fallback: retain PencilGrain's deterministic appearance algorithm,
# but rasterize only one grain cloud per captured source point.
pencil_render = method_body("if stroke.tool == .pencil && !stroke.isClosedFragment {",
                            "if points.count == 1 {")
assert "let subdivisions: Int = index == 0 ? 0 : 1" in pencil_render
assert "estimatedSteps" not in pencil_render
assert "PencilGrain.draw(in: ctx" in pencil_render
assert "PencilGrainAtlas" not in source

# P4 source-shape checks: preserve endpoints and associated pose/width while
# decimating Tape and rounded-marker sweep inputs before their per-pair hulls.
assert "enum StrokePointDecimator" in tape_source
assert "StrokePointDecimator.indices(points, minDistance: minDistance)" in tape_source
assert "let minDistance = max(1.5, height * 0.12)" in tape_source
assert "index == points.count - 1 ||" in tape_source
assert "roll: rolls.indices.contains(index) ? rolls[index] : 0" in tape_source
assert "StrokePointDecimator.indices(points, minDistance: minDistance)" in marker_source
assert "height(for: maximumWidth) * 0.12" in marker_source
assert "widths.indices.contains(index) ? widths[index] : 5" in marker_source

# P7 predicted touches are a disposable canvas-only ghost. They are converted
# after real/coalesced samples, never appended to the page, and cleared on lift.
live_pencil = method_body("private func drawPencil(", "private func stabilizeCurrentStroke(")
assert "let previousPrediction = clearPredictedGhost()" in live_pencil
assert "event?.predictedTouches(for: touch)" in live_pencil
assert "predictedGhostSamples = tool == .eraser ? []" in live_pencil
assert "ghost.samples.append(contentsOf: predictedGhostSamples)" in source
assert "page.strokes[page.strokes.count - 1].samples.append(contentsOf: predictedGhostSamples)" not in source
assert "private var predictedGhostInk: InkStroke?" in source
assert "private func clearPredictedGhost() -> CGRect" in source
assert "predictedGhostInk = nil" in method_body("private func clearPredictedGhost()",
                                                 "private func predictedInkBounds(")
assert "renderInk(ghost, in: ctx, frame: frame, preview: false, opacity: 0.55)" in source
cached_draw = method_body("private func drawCachedInk(",
                          "    /// A small UIKit renderer supplies")
assert "drawPredictedGhost(in: ctx, frame: frame)" in cached_draw
assert "drawInk(in: ctx, frame: frame, includePredictedGhost: true)" in cached_draw
canvas_ink = method_body("private func drawInk(in ctx: CGContext, frame: CGRect,",
                         "private func noteFoldSize(")
assert "includePredictedGhost: Bool = false" in canvas_ink
finish = method_body("private func finishTouches(", "private func resetPinchReference(")
assert finish.count("let stalePrediction = clearPredictedGhost()") == 2
assert finish.count("invalidateInk(stalePrediction)") == 2

# P11 source-shape checks: update the farthest displacement FROM FIRST, not
# the distance between consecutive samples. These checks do not establish
# UIKit behavior or device performance.
assert "private var liveStrokeMaxNormalizedExtent: CGFloat = 0" in source
assert "private var liveStrokeFarthestDelta = CGPoint.zero" in source
assert "liveRawSamples.first?.point" in source
assert "if extent > liveStrokeMaxNormalizedExtent {" in source
assert "liveStrokeFarthestDelta = CGPoint(x: dx, y: dy)" in source
assert "hypot(liveStrokeFarthestDelta.x * pageFrame.width," in source
assert "liveStrokeFarthestDelta.y * pageFrame.height) > 30" in source
assert "liveRawSamples.contains" not in source
assert source.count("liveStrokeMaxNormalizedExtent = 0") >= 2
assert source.count("liveStrokeFarthestDelta = .zero") >= 2

# Compare the original radial predicate against the max-radius form across
# representative paths and zoom widths. Both measure every point FROM p0.
aspect = 210 / 148
paths = [
    [(0.10, 0.20), (0.11, 0.20), (0.16, 0.21), (0.10, 0.20)],
    [(0.42, 0.37), (0.50, 0.44), (0.31, 0.62), (0.43, 0.38)],
    [(0.0, 0.0), (0.03, 0.01), (-0.02, 0.06), (0.0, 0.0)],
    # Several sub-threshold steps whose total displacement FROM p0 exceeds 30pt.
    [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.0)],
]
for points in paths:
    for page_width in (350.0, 700.0, 1400.0):
        x0, y0 = points[0]
        page_height = page_width * aspect
        old = any(hypot((x - x0) * page_width,
                        (y - y0) * page_height) > 30
                  for x, y in points)
        farthest = max(points, key=lambda point:
                       hypot(point[0] - x0, (point[1] - y0) * aspect))
        new = hypot((farthest[0] - x0) * page_width,
                    (farthest[1] - y0) * page_height) > 30
        assert old == new

stepwise = [(0.0, 0.0), (0.03, 0.0), (0.06, 0.0)]
step_width = 600.0
assert any(hypot((x - stepwise[0][0]) * step_width,
                 (y - stepwise[0][1]) * step_width * aspect) > 30
           for x, y in stepwise)
assert max(hypot((stepwise[i][0] - stepwise[i - 1][0]) * step_width,
                 (stepwise[i][1] - stepwise[i - 1][1]) * step_width * aspect)
           for i in range(1, len(stepwise))) <= 30

print("OK: S1/S2, P2/P3/P4/P7/S2.5/P11/P14/P15/P16 source contracts, "
      "13-scenario DEBUG audit contracts, plus 12 radial-from-first comparisons "
      "(static checks only; not a runtime benchmark)")
