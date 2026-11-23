"""Performance-path source contracts; these are not runtime benchmarks.

Run from the repository root: python3 scripts/check_performance.py
"""
from math import hypot
from pathlib import Path

root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
source = (root / f"GoodNotesBetaV{version}.swiftpm/Sources/NotebookView.swift").read_text()

# P2: preserve the smoother's arithmetic while reusing its bounded tail buffer.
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

# P11: replace the repeated historical scan with the exact max-radius predicate.
assert "private var liveStrokeMaxNormalizedExtent: CGFloat = 0" in source
assert "private var liveStrokeFarthestDelta = CGPoint.zero" in source
assert "if extent > liveStrokeMaxNormalizedExtent" in source
assert "liveStrokeFarthestDelta = CGPoint(x: dx, y: dy)" in source
assert "hypot(liveStrokeFarthestDelta.x * pageFrame.width," in source
assert "liveStrokeFarthestDelta.y * pageFrame.height) > 30" in source
assert "liveRawSamples.contains" not in source
assert source.count("liveStrokeMaxNormalizedExtent = 0") >= 2
assert source.count("liveStrokeFarthestDelta = .zero") >= 2
aspect = 210 / 148
paths = [
    [(0.10, 0.20), (0.11, 0.20), (0.16, 0.21), (0.10, 0.20)],
    [(0.42, 0.37), (0.50, 0.44), (0.31, 0.62), (0.43, 0.38)],
    [(0.0, 0.0), (0.03, 0.01), (-0.02, 0.06), (0.0, 0.0)],
]
for points in paths:
    for page_width in (350.0, 700.0, 1400.0):
        x0, y0 = points[0]
        old = any(hypot((x - x0) * page_width,
                        (y - y0) * page_width * aspect) > 30
                  for x, y in points)
        farthest = max(points, key=lambda point:
                       hypot(point[0] - x0, (point[1] - y0) * aspect))
        new = hypot((farthest[0] - x0) * page_width,
                    (farthest[1] - y0) * page_width * aspect) > 30
        assert old == new

print("OK: P2 scratch reuse and P11 extent predicate; no runtime benchmark")
