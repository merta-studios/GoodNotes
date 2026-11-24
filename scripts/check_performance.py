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
geometry_source = (sources / "Stroke.swift").read_text()
diagnostics_source = (sources / "PerformanceDiagnostics.swift").read_text()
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
                          "private var inkReferenceFrame:")
assert "ctx.fill(rect)" in canvas_draw
assert "ctx.fill(bounds)" not in canvas_draw
assert "UIGraphicsImageRenderer" not in canvas_draw
assert "updateLaserVisibleRegion()" not in canvas_draw
assert "One renderer owns both the live tail and committed ink" in canvas_draw
assert "drawCachedInk(in: ctx, frame: frame, dirty: rect)" in canvas_draw
assert "post-lift width jump from switching rasterizers" in canvas_draw
assert "insertSubview(pencilKitProjection" not in source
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
# The former DEBUG performance HUD was a visible app surface, not a test.
assert "setupPerfHUD" not in source
assert "perfMenuButton" not in source
assert "Gesture-Profile.txt" not in source

# S2 source-shape checks: visible page content lives in a bounded set of
# retained tiles, and drawing composites only the dirty viewport region.
assert "private struct InkTileKey: Hashable" in source
assert "private struct InkTile" in source
assert "private var inkTiles: [InkTileKey: InkTile] = [:]" in source
assert "private let inkTileSize: CGFloat = 256" in source
assert "private let inkTileViewportMargin: CGFloat = 128" in source
assert "private let inkTileRasterLimit: CGFloat = 3072" in source
assert "private let inkTileSupersampling: CGFloat = 1.08" in source
assert "inkTileCache.removeAll" not in source
cached_draw = method_body("private func drawCachedInk(", "private func drawSelectionTransform(")
assert "UIGraphicsImageRenderer" not in cached_draw
assert "page.strokes.filter" not in cached_draw
assert "ensureViewportInkTiles(frame: frame" in cached_draw
assert "drawInkTiles(in: ctx, frame: frame, clippedTo: dirty" in cached_draw
assert "limitedTo: dirty" in cached_draw
assert "renderInk(current, in: ctx, frame: frame, preview: false," in cached_draw
assert "commitStrokeToCache(page.strokes[index])" in method_body(
    "override func touchesEnded(", "override func touchesCancelled(")

# Pan/zoom keeps page-coordinate tiles in an LRU cache, builds visible misses
# during motion, and limits optional offscreen prefetch to one idle tile/pass.
viewport_update = method_body("private func ensureViewportInkTiles(",
                              "private func drawInkTiles(")
assert "inkViewportReferenceRects(frame: frame)" in viewport_update
assert "inkTileKeys(intersecting: regions.cache)" in viewport_update
assert "let visibleKeys = Set(inkTileKeys(intersecting: regions.visible))" in viewport_update
assert "removeInkTile(key)" not in viewport_update
assert "if !visible && (!allowResolutionUpgrade || sharpenedOneTile) { continue }" in viewport_update
assert "let buildScale = (allowResolutionUpgrade && !visible) ? targetScale : transientScale" in viewport_update
assert "makeInkTile(key, scale: buildScale" in viewport_update
assert "shouldSharpen" in viewport_update
assert "allowResolutionUpgrade" in viewport_update
trim_tiles = method_body("private func trimInkTiles(", "private var canBakeInkTilesWhileIdle")
assert "while inkTileCacheBytes > inkTileMemoryLimit" in trim_tiles
assert "(inkTiles[$0]?.lastUse ?? 0) < (inkTiles[$1]?.lastUse ?? 0)" in trim_tiles
assert "removeInkTile(oldest)" in trim_tiles
assert "private var inkCacheViewportRect: CGRect = .null" in source
assert "private func inkTileScale(frame: CGRect, keys: [InkTileKey])" in source
assert "pixelsPerReferencePoint" in source and "inkTileMemoryLimit" in source
assert "ctx.interpolationQuality = .high" in method_body(
    "private func drawInkTiles(", "private func drawCachedInk(")
assert "scheduleInkBake" not in source
assert "advanceInkBake" not in source
assert "private struct InkBake" not in source
cache_scale = method_body("private func cacheScale(for size: CGSize)",
                          "private func rebuildInkLayersIfNeeded(")
assert "return min(displayScale, 4096 / maxDimension)" in cache_scale
rebuild = method_body("private func rebuildInkLayers()",
                      "private func cacheScale(for size: CGSize)")
assert "ensureViewportInkTiles(frame: pageFrame" in rebuild
assert "rebuildStrokeIndex()" in rebuild
assert "commitStrokeToCache(nil)" not in rebuild
viewport_count = method_body("private func rebuildInkLayersIfNeeded(",
                             "private func commitStrokeToCache(")
assert "ensureViewportInkTiles(frame: pageFrame" in viewport_count
assert "pageGestureInProgress" not in viewport_count
assert "inkLayerSize != frame.size" not in viewport_count

# Mutations clear only intersecting cached tile slices and recompose indexed
# candidates in stable marker/ink/tape/note order.
rebake = method_body("private func rebakeInkRegion(", "private func performUndo(")
assert "cachedInkStrokes(" in rebake
assert "inkTileRect(for: key).intersects(clippedPageRegion)" in rebake
assert "bitmap.clear(clippedRegion)" in rebake
assert "renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false," in rebake
assert "tile.layers[layerIndex]" in rebake
assert "scheduleInkBake" not in rebake
changed = method_body("private func changedRegion(", "private func rebakeInkRegion(")
assert "dirtyRect(for: stroke, frame: localFrame)" in changed
append_tile = method_body("private func appendStrokeToInkTiles(",
                          "private func commitStrokeToCache(")
assert "renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false," in append_tile
assert "cachedBase: true, stage: .regionalRepair" in append_tile
assert "bitmap.clear" not in append_tile
assert "tile.layers[layerIndex] = layer" in append_tile
commit = method_body("private func commitStrokeToCache(",
                     "private func orderedLayerStrokes(")
assert "appendStrokeToInkTiles(stroke, dirty: dirty," in commit
assert "let appendKeepsStackingOrder = layer != 3 ||" in commit
assert "stroke.isNote && stroke.noteParent == nil" in commit
assert "rebakeInkRegion(dirty, previousStrokeCount: inkLayerCount)" in commit
assert "private func commitSelectionMutation" in source
assert "rasterAlreadyUpdated" in source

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
assert "renderInk(ghost, in: ctx, frame: frame, preview: false, opacity: 0.55," in source
cached_draw = method_body("private func drawCachedInk(",
                          "private func drawSelectionTransform(")
assert "drawPredictedGhost(in: ctx, frame: frame)" in cached_draw
assert "limitedTo: dirty" in cached_draw
assert "drawInk(in: ctx, frame: frame, includePredictedGhost: true)" not in cached_draw
canvas_ink = method_body("private func drawInk(in ctx: CGContext, frame: CGRect,",
                         "private func noteFoldSize(")
assert "includePredictedGhost: Bool = false" in canvas_ink
finish = method_body("private func finishTouches(", "private func resetPinchReference(")
assert finish.count("let stalePrediction = clearPredictedGhost()") == 2
assert finish.count("invalidateInk(stalePrediction)") == 2

# P17 source-shape checks: selection lookups no longer walk the whole page.
# The ID index is only trusted while every recorded slot still holds that ID,
# so a page mutation that has not rebuilt the index falls back to a scan
# instead of addressing a stale stroke. These checks prove neither hit-test
# parity nor the actual complexity of a page.
lookups = method_body("    // MARK: - Lasso, whole-stroke selection and editing",
                      "    private func updateSelectionOverlay()")
assert "page.strokes.filter { selectedIDs.contains($0.id) }" not in source
assert "private func strokeIndices(of id: UUID) -> [Int]" in lookups
assert "strokeIndicesByID[id]" in lookups
assert "cached.allSatisfy({ page.strokes.indices.contains($0) && page.strokes[$0].id == id })" in lookups
assert "for index in page.strokes.indices where page.strokes[index].id == id" in lookups
assert "private func indexOfStroke(withID id: UUID) -> Int?" in lookups
assert "strokeIndex[id]" in lookups
assert "private func indexedStroke(withID id: UUID) -> InkStroke?" in lookups
assert "private func indexedNote(withID id: UUID) -> InkStroke?" in lookups
assert "private func indexedNoteIndex(withID id: UUID) -> Int?" in lookups
# The selection keeps page order: the former filter walked page.strokes, so
# the index form must sort the collected indices instead of trusting Set order.
selection = method_body("    private var selectedStrokes: [InkStroke] {",
                        "    private func updateSelectionOverlay()")
assert "guard !selectedIDs.isEmpty else { return [] }" in selection
assert "indices.append(contentsOf: strokeIndices(of: id))" in selection
assert "if indices.count > 1 { indices.sort() }" in selection
assert "return indices.map { page.strokes[$0] }" in selection
assert "for id in selectedIDs" in selection
# Every former whole-page ID scan on the selection and hit-test paths is gone.
assert source.count("page.strokes.first(where: { $0.id ==") == 0
assert source.count("page.strokes.firstIndex(where: { $0.id ==") == 0
assert "page.strokes.firstIndex(where: { $0.id == id && $0.isNote })" not in source
assert "let stroke = indexedStroke(withID: id)\n        selectionDirectShape" in source
assert "if indexedStroke(withID: hit)?.isNote == true {" in source
assert "guard let index = indexOfStroke(withID: id) else { return }" in source
assert "let note = indexedStroke(withID: source)," in source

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

# Gesture-path source contracts. These guard intended work placement only;
# they are not timing measurements or behavior proofs.
eraser = method_body("private func eraseAtPoints(_ points: [CGPoint])",
                    "private func finishEraserPreview(")
assert "strokeIDs(near: sweep)" in eraser
assert "includingAlways" not in eraser
assert "eraserWorkingStrokes[index] =" in eraser
assert "page.strokes = page.strokes.flatMap" not in eraser
assert "rebuildStrokeIndex()" not in eraser
finish_eraser = method_body("private func finishEraserPreview(", "private func currentAppearance()")
assert "page.strokes = originalPage.indices.flatMap" in finish_eraser
assert "if tool == .eraser { finishEraserPreview(cancelled: false) }" in method_body(
    "private func finishTouches(", "private func resetPinchReference()")
assert "noteIndices.compactMap" in method_body("private func updateHoverCursor(updateLaser: Bool = true)",
                                                "private func positionSqueezeRing(at point: CGPoint)")
transform = method_body("private func updateSelectionTransform(", "private func joinFragmentsIfPossible(")
assert "for index in transformPreviewIndices" in transform
assert "transformBefore.map(updatedStroke)" not in transform
assert "private func prepareSelectionTransformRaster()" in source
assert "private func drawSelectionTransform(" in source
assert "drawSelectionTransform(in: ctx, frame: frame, dirty: dirty)" in cached_draw

# P18 source contracts for V59's reproduced hot paths and opt-in telemetry.
# They verify where work is scheduled, not actual latency on a device.
touches_began = method_body("override func touchesBegan(", "override func touchesMoved(")
touches_ended = method_body("override func touchesEnded(", "override func touchesCancelled(")
assert "rebuildStrokeIndex()" not in touches_began
assert "appendStrokeToIndex(page.strokes[index], at: index)" in touches_ended
assert "let transientScale = min(targetScale, inkTileInteractiveRasterScaleLimit)" in viewport_update
assert "var sharpenedOneTile = false" in viewport_update
assert "let maySharpenThisFrame = shouldSharpen && !sharpenedOneTile" in viewport_update
assert "scheduleInkTileBakeIfNeeded(frame: frame)" in viewport_update
assert "private func bakeNextInkTile(_ link: CADisplayLink)" in source
assert "let canSharpen = canBakeInkTilesWhileIdle" in cached_draw
assert "activePencil == nil && transformTouch == nil && fingers.isEmpty" in source
live_pencil = method_body("private func drawPencil(", "private func stabilizeCurrentStroke(")
assert "eraserSweepPoints.append(contentsOf: erasePoints)" in live_pencil
assert "eraseAtPoints(eraserSweepPoints)" in live_pencil
# Timing overhead is strictly opt-in on Pencil and eraser hot paths.
assert "performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0" in live_pencil
assert "if diagnosticStart > 0" in live_pencil
assert "let started = CACurrentMediaTime()" not in live_pencil
assert "performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0" in eraser
assert "if diagnosticStart > 0" in eraser
assert "let started = CACurrentMediaTime()" not in eraser
assert "for point in points" not in eraser
assert "InkGeometry.erase(current, along: points" in eraser
assert "InkGeometry.erasePrecision(current, along: points" in eraser
assert "InkGeometry.eraseWholeStrokes(current, along: points" in eraser
assert "cuts.sort { $0.lowerBound < $1.lowerBound }" in geometry_source
assert "merged[merged.count - 1] = last.lowerBound...max(last.upperBound, cut.upperBound)" in geometry_source
assert "case frameInterval" in diagnostics_source
assert "case tileBuildFailures" in diagnostics_source
assert "case eraserCandidates" in diagnostics_source
assert "case incrementalTileStrokeAppends" in diagnostics_source
assert "performanceDiagnostics.increment(.tileEvictions)" in source
assert "case touchMovedCallbacks" in diagnostics_source
assert "Self.hardwareIdentifier" in diagnostics_source
assert "ProcessInfo.processInfo.physicalMemory" in diagnostics_source
assert "usage.ru_maxrss" in diagnostics_source
assert "private static let slowEventLimit = 100" in diagnostics_source
assert "getrusage(RUSAGE_SELF, &usage)" in diagnostics_source

print("OK: source contracts and 12 radial-from-first comparisons; NOT a runtime performance test")
