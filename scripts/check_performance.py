"""Performance-path source contracts; these are not runtime benchmarks.

Run from the repository root: python3 scripts/check_performance.py
"""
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

print("OK: stabilization scratch buffer is reused; renderer performance is not measured")
