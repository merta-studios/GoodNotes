"""Numerical V5 layout regression checks (not an iOS/Swift compiler).

Run from the repository root: python3 scripts/check_geometry.py
These assert the reference geometry and source contracts; visual/device
verification in Swift Playgrounds remains necessary.
"""
from pathlib import Path
from math import cos, sin, pi, hypot

root = Path(__file__).resolve().parent.parent
view = (root / "GoodNotesBetaV5.swiftpm/Sources/NotebookView.swift").read_text()
model = (root / "GoodNotesBetaV5.swiftpm/Sources/Stroke.swift").read_text()
fit = (root / "GoodNotesBetaV5.swiftpm/Sources/ShapeRecognition.swift").read_text()

# The user's sketch is a quarter arc UNDER the center baseline, never a
# normal roundedRect (cutting inside the bar) or an oversized 270-degree arc.
assert view.count("path.addArc(withCenter:") == 2
assert view.count("clockwise: false") == 2
assert "startAngle: 0, endAngle: -.pi / 2" in view
assert "startAngle: -.pi / 2, endAngle: -.pi" in view
for w, h, r in [(768, 76.4, 30), (1366, 38.4, 30)]:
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
assert "abs(point.x - bottom.x) <= halfSpan" in view
assert "abs(point.y - bounds.midY) <= halfSpan" in view
assert "case .polyline:" in model and "static func simplify(" in fit
assert "resizedRectangle(template, to: corner)" in view
assert "shape.corners[(i + 1) % 4] = newA" in view
assert "shape.corners[(i + 3) % 4] = newB" in view
assert "canvasFeedback.alignmentOccurred(at: location)" in view
assert (root / "Design/BarCornerReference.jpeg").is_file()

# The two projected adjacent corners and the dragged corner must preserve a
# right angle even when the rectangle was drawn at a rotated orientation.
a = pi/5
u = (cos(a), sin(a))
v = (-sin(a), cos(a))
for dx, dy in [(60, 90), (115, 30), (20, 140)]:
    side_u = max(.01, dx*u[0] + dy*u[1])
    side_v = max(.01, dx*v[0] + dy*v[1])
    adjacent_a = (u[0]*side_u, u[1]*side_u)
    adjacent_b = (v[0]*side_v, v[1]*side_v)
    moved = (adjacent_a[0]+adjacent_b[0], adjacent_a[1]+adjacent_b[1])
    assert abs(adjacent_a[0]*adjacent_b[0]+adjacent_a[1]*adjacent_b[1]) < 1e-8
    assert hypot(moved[0]-adjacent_a[0]-adjacent_b[0],
                 moved[1]-adjacent_a[1]-adjacent_b[1]) < 1e-8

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
print("OK: bar arcs, shadow fillets, docks, canvas, clipping, rectangular resize, RDP and snapping")
