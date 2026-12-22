"""Numerical layout regression checks (not an iOS/Swift compiler).

Run from the repository root: python3 scripts/check_geometry.py
These assert the reference geometry and source contracts; visual/device
verification in Swift Playgrounds remains necessary.
"""
from pathlib import Path
from math import cos, sin, pi, hypot

root = Path(__file__).resolve().parent.parent
project = root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm"
view = (project / "Sources/NotebookView.swift").read_text()
model = (project / "Sources/Stroke.swift").read_text()
fit = (project / "Sources/ShapeRecognition.swift").read_text()

# The user's sketch is a quarter arc UNDER the center baseline, never a
# normal roundedRect (cutting inside the bar) or an oversized 270-degree arc.
# V205 (#5): two ADDITIONAL quarter arcs clip the sticky Bar-3 top corners under
# Bar 2's shoulders ("unter Bar 2 geclipt") — never over Bar 2.
# V206 (#4): four MORE quarter arcs cut the docked Bar-3 top corners along Bar 2's
# shoulder arcs (dockedBar3TopClippedPath) — the clip mask, not a margin.
assert view.count("path.addArc(withCenter:") == 8
assert view.count("clockwise: false") == 2
assert view.count("clockwise: true") >= 2  # V205-Schulter-Clip + bestehende Kurven
assert "startAngle: 0, endAngle: -.pi / 2" in view
assert "startAngle: -.pi / 2, endAngle: -.pi" in view
assert "startAngle: -.pi, endAngle: -.pi / 2, clockwise: true" in view
assert "startAngle: -.pi / 2, endAngle: 0, clockwise: true" in view
assert "clipTopLeftUnderArc" in view and "clipTopRightUnderArc" in view
# The shoulder clip arcs stay exactly in Bar 2's corner cutout boxes.
for w, r in [(768, 23), (320, 23)]:
    c = (w - r, r)
    pts = [(c[0]+r*cos(-pi/2 + pi/2*t), c[1]+r*sin(-pi/2 + pi/2*t))
           for t in [i/64 for i in range(65)]]
    assert hypot(pts[0][0]-c[0], pts[0][1]-(c[1]-r)) < 1e-8
    assert hypot(pts[-1][0]-w, pts[-1][1]-r) < 1e-8
    assert all(w-r-1e-9 <= x <= w+1e-9 and -1e-9 <= y <= r+1e-9 for x, y in pts)
    cl = (r, r)
    ptsl = [(cl[0]+r*cos(-pi-pi/2*t*-1), cl[1]+r*sin(-pi + pi/2*t)) for t in [i/64 for i in range(65)]]
    assert all(-1e-9 <= x <= r+1e-9 and -1e-9 <= y <= r+1e-9 for x, y in ptsl)
for w, h, r in [(768, 76.4, 23), (1366, 46, 23)]:
    right = (w-r, h+r)
    left = (r, h+r)
    path_right = [(right[0]+r*cos(-pi/2*t), right[1]+r*sin(-pi/2*t))
                  for t in [i/64 for i in range(65)]]
    path_left = [(left[0]+r*cos(-pi/2-pi/2*t), left[1]+r*sin(-pi/2-pi/2*t))
                 for t in [i/64 for i in range(65)]]
    assert hypot(path_right[0][0]-w, path_right[0][1]-(h+r)) < 1e-8
    assert hypot(path_right[-1][0]-(w-r), path_right[-1][1]-h) < 1e-8
    assert hypot(path_left[0][0]-r, path_left[0][1]-h) < 1e-8
    assert hypot(path_left[-1][0], path_left[-1][1]-(h+r)) < 1e-8
    assert all(0 <= x <= w and h <= y <= h+r for x, y in path_left+path_right)

# Short shoulder curves touch the triangle side and shaft tangentially.
assert "path.addQuadCurve(to: p(shoulderX + cut, -halfWidth)" in view
assert "path.addQuadCurve(to: p(shoulderX - cut, shoulderSide)" in view
for tilt in (0, .25, .5, .75, 1):
    tip_x, tip_half, half = 9, 6, 23
    shoulder = 46+45*tilt
    cut = min(10, (shoulder-tip_x)*.23)
    slope = (half-tip_half)/(shoulder-tip_x)
    side = half-slope*cut
    assert tip_x < shoulder-cut < shoulder+cut < (76+92*tilt)*2.25*(1+.5*tilt)
    assert abs((side-tip_half)/(shoulder-cut-tip_x)-slope) < 1e-10
    assert abs((half-side)/cut-slope) < 1e-10

assert "ctx.clip(to: frame)" in view and "ctx.restoreGState()" in view
assert "canvasLayoutSize != bounds.size" in view
assert "lastPreviewDock = region" in view
assert "abs(point.x - bottom.x) <= horizontalHalfSpan" in view
assert "abs(point.y - bounds.midY) <= sideHalfSpan" in view
assert "horizontalHalfSpan = dockSize.width / 2 + 70" in view
assert "case .polyline:" in model and "static func simplify(" in fit
assert "resizedRectangle(template, to: target)" in view
assert "shape.corners = corners" in view
assert "shape.start = opposite" in view
assert "shape.end = corners[handle]" in view and "projectionU" in view
assert "shape.end = snappedLineEnd(from: template.start," in view
assert "if let anchor {" in view
assert "if tool == .fineliner { reportSnap(strokeStartSnap) }" not in view
assert "counts.contains(where: { $0 < minimumSupport })" in fit
# V242 (#3d): The unified segmentation pipeline replaces the old chord/V
# heuristics — corner detection, per-span straight/Bezier classification,
# two-Bezier splits, and the winding/approach closure gates are the contracts.
assert "private static func cornerIndices(_ u: [CGPoint]) -> [Int]" in fit
assert "private static func classifySpan(" in fit
assert "if depth < 2 {" in fit
assert "abs(windingAngle) >= 4.4" in fit
assert "strokeApproachesStart(structurePoints" in fit
assert "recordCompletedGesture(suppressFinalLineResnap: wasDrawAndHoldStroke)" in view  # V198 (#4b)
assert "if undoStack.count > 30" in view and "if redoStack.count > 30" in view
assert "historyWidth = 2 * barHeight" in view
assert "pencilOnAccessory || overControls" in view
assert "if !hit { result.append(stroke); continue }" in model
assert "canvasFeedback.alignmentOccurred(at: location)" in view
assert not (root / "Design/BarCornerReference.jpeg").exists()
assert "private var barCornerRadius: CGFloat { 23 }" in view
assert "let radius = barCornerRadius" in view

# Existing axis-aligned shapes may still cross their opposite corner in all
# quadrants; the new rotated-fit case below must not lose that behavior.
for ox, oy in [(0, 0), (.42, .71)]:
    for tx, ty in [(-.15, -.2), (.1, -.2), (-.15, .2), (.1, .2)]:
        tx += ox; ty += oy
        left, right = min(ox, tx), max(ox, tx)
        top, bottom = min(oy, ty), max(oy, ty)
        corners = [(left, top), (right, top), (right, bottom), (left, bottom)]
        assert all(corners[i][1] == corners[(i+1)%4][1] or
                   corners[i][0] == corners[(i+1)%4][0] for i in range(4))
        assert (tx, ty) in corners and (ox, oy) in corners

# A tilted rectangle preserves perpendicular local axes and holds the dragged
# corner at the exact stylus coordinate (physical page coordinates).
for degrees in (27, 48, 78, 135):
    a = degrees*pi/180
    ux, uy = cos(a), sin(a)
    ox, oy = .32, .48
    tx, ty = .73, .69
    dx, dy = tx-ox, ty-oy
    u = dx*ux+dy*uy
    v = -dx*uy+dy*ux
    next_corner = (ox-uy*v, oy+ux*v)
    prev_corner = (ox+ux*u, oy+uy*u)
    assert hypot(next_corner[0]+prev_corner[0]-ox-tx,
                 next_corner[1]+prev_corner[1]-oy-ty) < 1e-10
    assert abs((next_corner[0]-ox)*(prev_corner[0]-ox) +
               (next_corner[1]-oy)*(prev_corner[1]-oy)) < 1e-10
    assert abs(hypot(tx-ox,ty-oy) - hypot(u,v)) < 1e-10
    snapped = round((a + 20*pi/180)/(pi/4)) * pi/4
    assert abs(snapped - pi/4*round(snapped/(pi/4))) < 1e-10
assert "let corners = fitted.map { pagePoint($0) }" in fit
assert "let clippedShapes = erasePrecision(shapes" in model

# Angular quantization maintains physical length and snaps to 45° multiples.
for angle in [i*pi/4 + pi/100 for i in range(-4, 5)]:
    dx, dy = cos(angle), sin(angle)
    nearest = round(__import__('math').atan2(dy,dx)/(pi/4))
    target = (cos(nearest*pi/4), sin(nearest*pi/4))
    assert abs(hypot(*target)-1) < 1e-10
    assert abs(target[0]*dy-target[1]*dx) < .04

# Reference RDP invariant: a six-turn zigzag must not collapse to a single
# quadratic segment. This mirrors the tolerance condition in Swift.
zigzag = [(0, 0), (25, 25), (50, -25), (75, 25), (100, -25), (125, 25)]
def farthest(points, first, last):
    ax, ay = points[first]; bx, by = points[last]
    dx, dy = bx-ax, by-ay
    def d(p):
        t = max(0, min(1, ((p[0]-ax)*dx+(p[1]-ay)*dy)/(dx*dx+dy*dy)))
        return hypot(p[0]-ax-t*dx, p[1]-ay-t*dy)
    return max(range(first+1,last), key=lambda i:d(points[i]), default=None)
keep = {0, len(zigzag)-1}
stack = [(0,len(zigzag)-1)]
while stack:
    start, end = stack.pop()
    idx = farthest(zigzag,start,end)
    if idx is not None:
        ax,ay=zigzag[start]; bx,by=zigzag[end]; px,py=zigzag[idx]
        t=max(0,min(1, ((px-ax)*(bx-ax)+(py-ay)*(by-ay))/((bx-ax)**2+(by-ay)**2)))
        if hypot(px-ax-t*(bx-ax),py-ay-t*(by-ay)) > 2.5:
            keep.add(idx);stack.extend([(start,idx),(idx,end)])
assert len(keep) >= 5
# V14: a corner keeps its local (rotated) rectangle's aspect ratio.
for theta in (0, pi/6, pi/2, -pi/3):
    width, height = 200., 120.
    u = (cos(theta), sin(theta))
    v = (-sin(theta), cos(theta))
    scale = 1.35
    resized = [(0, (height-height*scale)/2),
               (width*scale, (height-height*scale)/2),
               (width*scale, (height+height*scale)/2),
               (0, (height+height*scale)/2)]
    quad = [(u[0]*x+v[0]*y, u[1]*x+v[1]*y) for x,y in resized]
    new_width = hypot(quad[1][0]-quad[0][0], quad[1][1]-quad[0][1])
    new_height = hypot(quad[3][0]-quad[0][0], quad[3][1]-quad[0][1])
    assert abs(new_width/new_height - width/height) < 1e-10
    assert abs((quad[1][0]-quad[0][0])*(quad[3][0]-quad[0][0]) +
               (quad[1][1]-quad[0][1])*(quad[3][1]-quad[0][1])) < 1e-8
# Corner handles use a common factor about the opposite corner; edge handles
# change exactly one dimension, regardless of the frame's rotation.
for w, h, du, dv in [(200., 120., 60., 0.), (200., 120., 0., 35.),
                     (200., 120., -50., -20.)]:
    ux, vy = (w + du) / w, (h + dv) / h
    ratio = max(.004, ux if abs(ux - 1) >= abs(vy - 1) else vy)
    assert abs((w*ratio)/(h*ratio) - w/h) < 1e-10
    assert abs((w+du)/h - w/h) > 1e-8 if du else abs(w/(h+dv) - w/h) > 1e-8
# The zoom limit resists extra pinching and springs back to eight.
max_zoom = 8.
for request in (8.1, 8.5, 10., 50.):
    excess = request - max_zoom
    display = max_zoom + .65*excess/(.65+excess)
    assert max_zoom < display < min(request, max_zoom+.65)
# A deliberate roll starts only after 90°; remaining angle can snap to 45°.
assert abs(89*pi/180) < pi/2 <= abs(90*pi/180)
assert max(0, abs(89*pi/180) - pi/2) == 0
assert abs(max(0, abs(100*pi/180) - pi/2) - 10*pi/180) < 1e-10
assert "angle = -signedBeyond" in view  # V87 (#4): barrel roll flipped back & pivoted around Apple Pencil point.
assert "let snappedAngle = CGFloat(direction) * eighthTurn" in view  # Shared 45-degree line guide.
print("OK: bar arcs, docks, canvas, rotated corner resize, snapping, history and geometry")
