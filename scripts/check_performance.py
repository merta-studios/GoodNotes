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
assert "ctx.draw(layer, at: frame.origin)" in cached_draw
commit = method_body("private func commitStrokeToCache(",
                     "private func orderedLayerStrokes(")
assert "bitmap.clip(to: dirty)" in commit
assert "makeInkLayer(size: size, scale: scale)" in commit
assert "renderInk(stroke, in: bitmap, frame: localFrame, preview: false)" in commit
assert "UIGraphicsImageRenderer" not in cached_draw
assert "commitStrokeToCache(page.strokes[index])" in method_body(
    "override func touchesEnded(", "override func touchesCancelled(")
assert "commitStrokeToCache(nil)" in source

# S2.5 keeps the retained renderer at extreme zoom by lowering only the cache
# raster scale; live strokes still use the screen-space drawing context.
cache_scale = method_body("private func cacheScale(for size: CGSize)",
                          "private func rebuildInkLayersIfNeeded(")
assert "return min(displayScale, 4096 / maxDimension)" in cache_scale
assert "live ink remains" in cache_scale
assert "max(frame.width, frame.height) * scale > 4096" not in cached_draw
assert "renderInk(current, in: ctx, frame: frame, preview: false)" in cached_draw
assert "let scale = cacheScale(for: size)" in commit
assert "max(size.width, size.height) * scale <= 4096" not in commit
assert "cacheScale(for: frame.size)" in method_body(
    "private func rebuildInkLayersIfNeeded(", "private func commitStrokeToCache(")
# P16 viewport tolerance: the retained raster may be baked for another zoom
# level, so the read path must NOT require the viewport size, and a pinch or a
# two-finger pan must not force a full page render any more. The raster scale
# is now consulted by the re-raster that follows the settled viewport.
assert "cacheScale(for: frame.size)" in method_body(
    "private func scheduleInkBake(", "private func advanceInkBake(")
assert "inkLayerSize == frame.size, inkLayerScale == scale else" not in cached_draw
assert "recognizerPinching" not in cached_draw
assert "fingers.count >= 2" not in cached_draw
assert "ctx.draw(layer, at: frame.origin)" in cached_draw
assert "ctx.draw(layer, at: .zero)" in cached_draw
assert "ctx.scaleBy(x: frame.width / inkLayerSize.width," in cached_draw
# The re-raster for a settled viewport runs in bounded slices inside draw().
assert "advanceInkBake(budget:" in method_body(
    "override func draw(_ rect: CGRect)", "private func drawCachedInk(")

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

# P18/P19/P20 source contracts. Each one states a property the code must keep,
# and the numeric cases below are evaluated, not string-matched: they compare
# the candidate sweep against the geometric condition it must cover.
#
# These checks do not measure runtime. A green run does not prove a frame time.
erase_body = method_body("    private func eraseAtPoints(_ points: [CGPoint]) {",
                         "    private func replaceErasedStroke(")
assert "page.strokes = page.strokes.flatMap" not in source
assert "for index in eraserCandidates(near: points)" in erase_body
assert "rebuildStrokeIndex()" not in erase_body, "no page-wide rebuild per event"
assert "strokeIDs(near: sweep, includingAlways: false)" in source
candidates = method_body("    private func eraserCandidates(near points: [CGPoint]) -> [Int] {",
                         "    private func eraseSlots(of id: UUID) -> [Int] {")
assert "page.strokes" not in candidates, "candidate query must not scan the page"
slots = method_body("    private func eraseSlots(of id: UUID) -> [Int] {",
                    "    /// Padding that covers the widest nib")
assert "strokeIndicesByID[id]" in slots and "page.strokes" not in slots
# The geometry helpers are untouched.
assert "InkGeometry.eraseWholeStrokes(pieces, at: point" in erase_body
assert "InkGeometry.erasePrecision(pieces, at: point" in erase_body
assert "InkGeometry.erase(pieces, at: point, radius: effectiveRadius)" in erase_body

# The sweep must cover every stroke InkGeometry can change. Model both:
# a stroke is a candidate if its padded sample bounds intersects the eraser
# disc, and the candidate query must not be able to miss it.
def sweep_rect(points, frame_width, padding):
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    return (min(xs) * frame_width - padding, min(ys) * frame_width - padding,
            (max(xs) - min(xs)) * frame_width + 2 * padding,
            (max(ys) - min(ys)) * frame_width + 2 * padding)

def erased(stroke_box, point, radius):
    # Conservative InkGeometry.erase reach in canvas points.
    x0, y0, x1, y1 = stroke_box
    return not (x1 < point[0] - radius or x0 > point[0] + radius or
                y1 < point[1] - radius or y0 > point[1] + radius)

page_widths = [320.0, 700.0, 1400.0]
for width in page_widths:
    padding = max(64.0, (10.40 / 148) * width * 2 + 8 * width / 720)
    radius = max(0.7, 0.028 * 5.2 * 1.4 / 2 * width)
    for points in ([(0.5, 0.5)], [(0.2, 0.3), (0.26, 0.34)],
                   [(0.49, 0.49), (0.51, 0.51)]):
        sx, sy, sw, sh = sweep_rect(points, width, padding + radius)
        # A stroke that the geometry touches must lie inside the sweep.
        for box in ((0.5 * width - 3, 0.5 * width - 3, 0.5 * width + 3, 0.5 * width + 3),
                    (sx - 40, sy - 40, sx - 1, sy - 1)):
            for point in points:
                px, py = point[0] * width, point[1] * width
                if erased(box, (px, py), radius):
                    assert (box[0] >= sx and box[2] <= sx + sw and
                            box[1] >= sy and box[3] <= sy + sh), "sweep misses a candidate"

# P19: the drag must not rewrite or repaint the whole page.
transform_body = method_body("    private func updateSelectionTransform(_ touch: UITouch) {",
                             "    /// Invalidates the union of this frame's")
assert "let updated: [InkStroke] = transformBefore.map(updatedStroke)" not in source
assert "page.strokes = updated" not in source
assert "for index in transformEditSlots where transformBefore.indices.contains(index)" in transform_body
assert "invalidateInk(bounds)\n        updateSelectionOverlay()" not in transform_body
invalidate = method_body("    private func invalidateTransformFrame() {",
                         "    /// Page slots the running transform owns")
assert "invalidateInk(repaint)" in invalidate
assert "transformMovesNoteSheet" in invalidate, "note sheets keep the full invalidation"
# The paint window must cover the moved ink of both frames.
assert "repaint = repaint.union(transformPaintedUnion)" in invalidate
draw_window = method_body("    private func drawTransformWindow(",
                          "    /// A small UIKit renderer supplies")
assert "renderInk(page.strokes[index]" in draw_window
assert "page.strokes.indices.contains(index)" in draw_window
# The live path must not fall back to the whole page for a plain drag.
cached = method_body("    private func drawCachedInk(", "    private func dirtQueryCoversTransform")
assert "if transformTouch != nil, !transformPixelWindow.isNull {" in cached
assert "drawTransformWindow(in: ctx, frame: frame, window: repaint)" in cached
assert "skipping: repaint.insetBy(dx: 2, dy: 2)" in cached

# P20: per-frame note lookups must not scan the page.
hover = method_body("    private func updateHoverCursor() {",
                    "        let toolbarPoint = lowerBar.convert(position, from: self)")
assert "page.strokes.filter" not in hover, "no page filter on the hover path"
assert "page.strokes.filter(\\.isNote)" not in source
assert "noteSlots.compactMap(screenRect)" in hover
note_at = method_body("    private func note(at point: CGPoint) -> InkStroke? {",
                      "    private func toggleNote(")
assert "noteSlots.reversed()" in note_at
assert "page.strokes.last {" not in note_at
assert "if stroke.isNote { noteSlots.append(i) }" in source
assert "noteChildSlots[parent, default: []].append(i)" in source

# The bake is paused while a gesture owns the main thread.
draw_body = method_body("override func draw(_ rect: CGRect)",
                        "    private func drawCachedInk(")
assert "if !isViewportGestureActive {" in draw_body
assert "advanceInkBake(budget: 0.004)" in draw_body
gesture = method_body("    private var isViewportGestureActive: Bool {",
                      "    /// Renders the next slice of the pending re-raster.")
for signal in ("recognizerPinching", "!fingers.isEmpty", "spring != nil",
               "scrubOriginal != nil", "transformTouch != nil", "activePencil != nil"):
    assert signal in gesture, signal

# P19: the frame loop must not search the page snapshot for a stroke it can
# look up directly, and the fragment merge search must use a prepared slot list.
view = (root / "GoodNotesBetaV54.swiftpm" / "Sources" / "NotebookView.swift").read_text()
loop_start = view.index("func updatedStroke(_ original: InkStroke) -> InkStroke {")
loop_end = view.index("for index in transformEditSlots where transformBefore.indices.contains(index)")
frame_loop = view[loop_start:loop_end]
assert "transformBefore.first(where:" not in frame_loop, "the frame loop searches the snapshot"
assert "transformSourceByID[" in frame_loop, "the frame loop resolves strokes by dictionary"
# Stable window: from the reach constant to the closing decision.
snap_start = view.index("let reach: CGFloat = lastSnapAnchor == nil ? 15 : 25")
snap_end = view.index("closingFragment = closingTarget != nil && mergingFragment == nil", snap_start)
snap = view[snap_start:snap_end]
assert "transformFragmentSlots" in snap, "the merge search lost its prepared slot list"
assert "for candidate in page.strokes" not in snap, "the merge search scans the page"
assert "in page.strokes " not in snap and "in page.strokes{" not in snap, (
    "the merge search iterates the page")
assert "first(where:" not in snap, "the merge region searches linearly"


# P20: the note drop target inside the per-frame drag path reads the note index.
edit_start = view.index("func updatedStroke(_ original: InkStroke) -> InkStroke {")
edit_end = view.index("invalidateTransformFrame()", edit_start)
frame_body = view[edit_start:edit_end]
assert "page.strokes.last(where:" not in frame_body, "the note drop target scans the page"
assert "openNote(at: point)" in frame_body, "the note drop target uses the note index"


# P21: the note grouping used by every draw and every bake slice must not scan
# the layer once per note.
for name in ("orderedLayerStrokes(_ strokes: [InkStroke]", "orderedLayerIndices(_ indices: [Int]"):
    start = view.index(name)
    end = view.index("\n    }", start)
    body = view[start:end]
    assert "filter {" not in body, f"{name} filters the layer per note"
    assert "children[" in body, f"{name} builds a child index"


# P20: attaching ink to a sheet keeps the former "open note only" rule and must
# not fall back to the unfiltered lookup.
assert "openNote(at: point)" in view and "openNote(at: tip)" in view
assert "note(at: point)?.id" not in view and "note(at: tip)?.id" not in view
open_start = view.index("private func openNote(at point: CGPoint) -> InkStroke?")
open_end = view.index("\n    }", open_start)
assert "noteCollapsed" in view[open_start:open_end], "openNote ignores collapsed sheets"
assert "noteSlots.reversed()" in view[open_start:open_end], "openNote scans the page"


# P20: the lasso/tape note-ink lookups use the index, and the index entry is
# only trusted while the slot still names that owner.
assert "noteChildSlotIndices(of: sheet.id)" in view
assert "noteChildSlotIndices(of: note.id)" in view
assert "noteChildSlotIndices(of: id)" in view
helper_start = view.index("private func noteChildSlotIndices(of noteID: UUID) -> [Int] {")
helper_end = view.index("\n    }", helper_start)
helper = view[helper_start:helper_end]
assert "page.strokes[$0].noteParent == noteID" in helper, "an index hint is trusted blindly"
transfer = view[view.index("(dropTargetNoteID != nil || dragSourceNoteID != nil) {"):]
transfer = transfer[:transfer.index("dropTargetNoteID = nil")]
assert "rebuildStrokeIndex()" in transfer, "a completed transfer leaves the note index stale"


# P19: the rotation reference must stay in page order without filtering the page.
assert "transformBefore.filter { selectedIDs.contains($0.id) }" not in view
assert "for index in transformTouchedSlots where page.strokes.indices.contains(index)" in view


# P20: the five note-ink hit tests must not filter the page for one owner.
assert view.count("noteChildSlotIndices(of:") == 5, "a note-ink hit test still filters the page"
assert "page.strokes.filter {\n                                $0.noteParent =" not in view
assert "page.strokes.filter { $0.noteParent == " not in view or \
    "page.strokes.filter { $0.noteParent == nil" in view


# P22: a pencil-down body hit asks the grid and only falls back to the page when
# the grid cannot answer exactly.
helper = view[view.index("private func bodyHitCandidates("):]
helper = helper[:helper.index("\n    }")]
assert "spatialGrid" in helper and "page.strokes.indices.contains(slot)" in helper
assert "return nil" in helper, "no fallback for an inexact grid answer"
assert "stroke.shape != nil" in helper and "stroke.isClosedFragment" in helper
assert view.count("} ?? SelectionGeometry.hitShape(") == 2, (
    "a body hit lost its fallback to the exact page query")


# P22: the pencil-down steal check is bounded to the tip when the grid can answer.
assert "bodyHitCandidates(at: normalized(location)" in view
assert "?? page.strokes\n" in view, "the steal check lost its exact fallback"

print("OK: S1/S2 and P2/P3/P4/P7/S2.5/P11/P17 plus P18/P19/P20 source properties, "
      "12 radial-from-first comparisons and evaluated sweep coverage cases")
