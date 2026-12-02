#!/usr/bin/env python3
"""Guard known-good V144 page insertion and gesture code, except upper elasticity."""
from pathlib import Path
from hashlib import sha256
root = Path(__file__).resolve().parent.parent
v = (root / 'VERSION').read_text().strip()
s = (root / f'GoodNotesBetaV{v}.swiftpm/Sources/NotebookView.swift').read_text()
checks = [
    ('    private func insertNewPages(', '    private func appendNewPage(', 'a567a089e63df435a1645220c325ff60602ee431b58a2c48c32d195bdad2a0cc'),
    ('    private func ownedRubber(', '    @objc private func handleOwnedPinch(', '71d1c3cdea6d06b989a171eb3028bf00f334265e746780d56fd892ed98275533'),
    ('private final class PaperMotionLayer:', 'private final class PaperMotionHostView:', 'c17bb830c0f9a69a5ec07e0bddaa583357f4b66cf176c09c5a48d9114494b084'),
    ('    @objc private func handleOwnedPinch(', '    func viewForZooming(', '5d6913a42a87d4295861a7f747b12de90dde4609e219bdce40a6a46b209eb1d7'),
    ('    private func rubberBandZoom(', '    private func rubberBand(_ point:', '80a2a738f43c6d6596f56e4b1dcef50cdd0de22890daac39f0ba178ee4700620'),
]
for start, end, expected in checks:
    i = s.index(start); segment = s[i:s.index(end, i)]
    segment = segment.replace('effectiveMaximumZoom * 0.30', 'effectiveMaximumZoom * 0.28')
    assert sha256(segment.encode()).hexdigest() == expected, f'V144 regression: {start}'
assert 'if !contentSizeChanged, shiftKind == .sidebar' in s
assert '!ownedNavigationActive, !isAnimatingPageJump, !paperMotion.isAnimating' in s
assert s.count('effectiveMaximumZoom * 0.30') == 5
print('OK: V144 insertion, shared pan physics and layer preserved; guarded resize/sidebar and zoom constants')
