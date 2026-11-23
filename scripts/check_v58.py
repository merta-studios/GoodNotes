"""V58 integration checks: layer compositing and cached selection placement.

These are source contracts plus a small, dependency-free model of the two hot
paths that V58 rewrote. They are NOT device measurements: the iPad/Pencil test
and Instruments profiling remain the only proof of runtime behaviour.
"""
from pathlib import Path
import re

root = Path(__file__).resolve().parent.parent
version = (root / "VERSION").read_text().strip()
p = root / f"GoodNotesBetaV{version}.swiftpm/Sources"
v = (p / "NotebookView.swift").read_text()


def method_body(start_signature, end_signature):
    start = v.index(start_signature)
    end = v.index(end_signature, start + len(start_signature))
    return v[start:end]


# --- V58 core: pan/zoom frames must not rasterize page content --------------
canvas_draw = method_body("override func draw(_ rect: CGRect)",
                          "/// Transient ink only.")
assert "drawCachedInk(" not in canvas_draw, \
    "the canvas view must not composite page pixels during navigation"
assert "setShadow(" in canvas_draw, \
    "the canvas view only paints the sheet when it owns it (no retained raster)"
assert "guard pageBackingView.isHidden else { return }" in canvas_draw

live = method_body("fileprivate func drawLiveInk(",
                   "private func drawCachedInk(")
assert "drawCachedInk(in: ctx, frame: frame, dirty: rect)" in live

assert "private let pageBackingView = UIView(frame: .zero)" in v
assert "private let liveInkView = LiveInkView(frame: .zero)" in v
assert "class LiveInkView: UIView" in v
assert "private var pageBackingImage: CGImage?" in v
assert "private func refreshPageBackingImage()" in v
assert "private func layoutPageBacking()" in v
assert "private func pageBackingDidChange()" in v
assert "private func syncLiveInkLayers()" in v

# The flattened bitmap is produced once per edit from the retained layers.
flatten = method_body("private func refreshPageBackingImage()",
                      "private func layoutPageBacking()")
assert "bitmap.draw(layer, at: .zero)" in flatten
assert "bitmap.scaleBy(x: scale, y: scale)" in flatten
assert "renderInk(" not in flatten, \
    "flattening must composite retained pixels, never replay vector strokes"

# Positioning the page layer is transform-only.
layout = method_body("private func layoutPageBacking()",
                     "private func pageBackingDidChange()")
assert "CATransaction.setDisableActions(true)" in layout
assert "pageBackingView.frame = frame" in layout
assert "renderInk(" not in layout
assert "drawInk(" not in layout

# The transient layer carries only the uncommitted tail and live ink.
tail = method_body("private func drawLiveTail(",
                   "private func drawSelectionTransform(")
assert "let tailStart = inkLayerCount" in tail
assert "drawPredictedGhost(in: ctx, frame: frame)" in tail
assert "inkLayers[" not in tail, \
    "committed page pixels come from the composited page layer"

# --- navigation paths must not request a page repaint ----------------------
for signature, end in (
        ("@objc private func handleCanvasPinch(", "override func touchesBegan("),
        ("private func startSpring(", "@objc private func handleHover("),
        ("@objc private func springStep()", "@objc private func handleHover(")):
    body = method_body(signature, end)
    assert "invalidateInk(bounds)" not in body, \
        f"{signature} still repaints the whole page per frame"
    assert "syncLiveInkLayers()" in body, f"{signature} must only move the page layer"

moved = method_body("override func touchesMoved(", "override func touchesEnded(")
assert moved.count("syncLiveInkLayers()") >= 2
assert moved.count("invalidateInk(bounds)") == 0

# --- every cache mutation refreshes the composited bitmap ------------------
assert "pageBackingDidChange()" in method_body("private func invalidateInkLayers()",
                                               "    private struct HistoryEntry")
assert "pageBackingDidChange()" in method_body("private func rebakeInkRegion(",
                                               "private func performUndo(")
commit = method_body("private func commitStrokeToCache(",
                     "private func orderedLayerStrokes(")
assert "pageBackingDidChange()" in commit
assert "invalidateInk(viewDirty)" in commit

# --- selection placement uses one cached bitmap ---------------------------
assert "private func prepareSelectionRaster()" in v
assert "private func rasterizeSelection(from source: [InkStroke])" in v
assert "private func rebuildSelectionRasterAtCurrentPlacement()" in v
assert "private let transformSelectionLayer" not in v
assert "private var transformSelectionLayer: CGLayer?" in v
assert "private var transformLiveAffine = CGAffineTransform.identity" in v
assert "private func selectionAffine(_ apply: (CGPoint) -> CGPoint) -> CGAffineTransform" in v
assert "prepareSelectionRaster()" in method_body("private func prepareSelectionTransformRaster(",
                                                 "    /// Resolve an immutable gesture-start stroke")
place = method_body("private func updateSelectionTransform(",
                    "private func joinFragmentsIfPossible(")
assert "transformLiveAffine = selectionAffine(apply)" in place
assert "rebuildSelectionRasterAtCurrentPlacement()" in place
# A pure placement must not re-render the selected strokes per sample.
assert "for stroke in orderedLayerStrokes(strokes" not in place
footprint = method_body("private func drawSelectionFootprint(",
                        "    /// A small UIKit renderer supplies")
assert "ctx.concatenate(transformLiveAffine)" in footprint
assert "for layerIndex in 0...3 {\n                let layerIndices" in footprint, \
    "the exact vector path stays as the fallback for geometry edits"

# --- per-sample work that used to walk the view tree ----------------------
assert "private var cachedTextInputFrames: [CGRect]?" in v
assert "if let cached = cachedTextInputFrames," in v
assert "cachedTextInputSubviewCount == subviews.count" in v

# The selection is resolved once per overlay pass instead of five times.
overlay = method_body("private func updateSelectionOverlay()",
                      "private func setSelectionBarVisible(")
assert overlay.count("selectedStrokes") == 1, \
    "updateSelectionOverlay must resolve the selection exactly once"
controls = method_body("private func layoutSelectionControls()",
                       "private func reconcileSelectionAfterHistory(")
assert controls.count("selectedStrokes") == 1

# --- hex colour parsing is cached for repeated stroke rendering -----------
prefs = (p / "PenPreferences.swift").read_text()
assert "private static var colorCache: [String: UIColor] = [:]" in prefs
assert "if let cached = colorCache[hex] { return cached }" in prefs
assert "if colorCache.count < 256 { colorCache[hex] = color }" in prefs

# --- eraser sweep stays local and covers its own travel ------------------
eraser = method_body("private func eraseAtPoints(",
                     "private func finishEraserPreview(")
assert "strokeIDs(near: sweep, includingAlways: true)" in eraser
assert "if let previous {" in eraser
# The erase sweep is repainted above the page layer; it may only whiten paper
# where a paper-backed layer actually changed (opaque tape/notes keep theirs).
sweep = method_body("private func drawErasedSweep(",
                    "    /// Paint only ink that the composited page layer does not contain:")
assert "if changedMarkers {" in sweep
assert "piece.tool == .highlighter" in sweep and "piece.tool == .pencil" in sweep
assert "drawInk(in: ctx, frame: frame, includePredictedGhost: true, limitedTo: dirty)" in sweep
assert "rebuildStrokeIndex()" not in eraser
assert "page.strokes = page.strokes.flatMap" not in eraser

# --- Version integration -------------------------------------------------
for name in ("NoteFold", "NoteUnfold"):
    assert (root / f"GoodNotesBetaV{version}.swiftpm/Resources/ToolIcons.xcassets/"
            f"{name}.imageset/{name}.png").stat().st_size > 8000
assert 'struct GoodNotesBetaV59App: App' in (p / "GoodNotesBetaV59App.swift").read_text()
assert (root / "GoodNotesBetaV57.swiftpm").exists() is False

# --- Small model of the placement math ------------------------------------
# `apply` is affine in page coordinates. The canvas affine built from three
# mapped page points must reproduce the composite mapping for every corner of
# the page, so a cached selection bitmap lands exactly where the vectors would.
import math

width, height = 420.0, 596.0
page_origin = (12.0, 34.0)


def apply_factory(dx, dy, angle, scale, center):
    cos_a, sin_a = math.cos(angle), math.sin(angle)

    def apply(point):
        ox, oy = point[0] - center[0], point[1] - center[1]
        return (center[0] + dx + scale * (ox * cos_a - oy * sin_a),
                center[1] + dy + scale * (ox * sin_a + oy * cos_a))

    return apply


def affine_from(apply, w, h, origin):
    a0 = apply((0.0, 0.0))
    a1 = apply((1.0, 0.0))
    a2 = apply((0.0, 1.0))
    beta = a1[0] - a0[0]
    gamma = a2[0] - a0[0]
    eps = a1[1] - a0[1]
    zeta = a2[1] - a0[1]
    a = beta
    b = h * eps / w
    c = w * gamma / h
    d = zeta
    tx = origin[0] + w * a0[0] - a * origin[0] - c * origin[1]
    ty = origin[1] + h * a0[1] - b * origin[0] - d * origin[1]
    return a, b, c, d, tx, ty


cases = [
    (0.08, 0.0, 0.0, 1.0),
    (0.0, -0.12, 0.0, 1.0),
    (0.03, 0.05, 0.7, 1.0),
    (-0.05, 0.02, -1.2, 1.35),
]
for dx, dy, angle, scale in cases:
    center = (0.35, 0.42)
    apply = apply_factory(dx, dy, angle, scale, center)
    a, b, c, d, tx, ty = affine_from(apply, width, height, page_origin)
    for page_point in ((0.0, 0.0), (0.2, 0.3), (0.6, 0.75), (1.0, 1.0)):
        moved = apply(page_point)
        expected_x = page_origin[0] + width * moved[0]
        expected_y = page_origin[1] + height * moved[1]
        canvas_x = page_origin[0] + width * page_point[0]
        canvas_y = page_origin[1] + height * page_point[1]
        got_x = a * canvas_x + c * canvas_y + tx
        got_y = b * canvas_x + d * canvas_y + ty
        assert abs(got_x - expected_x) < 1e-9, (page_point, got_x, expected_x)
        assert abs(got_y - expected_y) < 1e-9, (page_point, got_y, expected_y)


# The footprint a selection leaves behind is only repainted while it still
# overlaps the moved selection: leaving it must happen exactly once, so a long
# drag costs one repaint of the source, not one per sample.
def needs_repaint(source, moved):
    return not (source[2] < moved[0] or moved[2] < source[0] or
                source[3] < moved[1] or moved[3] < source[1])


stationary = (0.0, 0.0, 10.0, 10.0)
assert needs_repaint(stationary, (5.0, 5.0, 15.0, 15.0))
assert not needs_repaint(stationary, (30.0, 30.0, 40.0, 40.0))

print("OK: V58 composited page backing, cached selection placement, "
      "affine math; NOT a device performance test")
