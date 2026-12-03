#!/usr/bin/env python3
"""Source regression contracts, not an iPad/Metal runtime test."""
from pathlib import Path
from check_v143 import check_swift_delimiters
root=Path(__file__).resolve().parent.parent
assert (root/'VERSION').read_text().strip()=='150'
src=root/'GoodNotesBetaV150.swiftpm/Sources'
for f in src.glob('*.swift'): check_swift_delimiters(f)
nb=(src/'NotebookView.swift').read_text()
z=(src/'ZoomViewFeature.swift').read_text()
assert 'addGestureRecognizer(fingerTap)' in nb
assert 'if gestureRecognizer === fingerTapRecognizer' in nb
assert 'createTableByFingerTap(at: location)' in nb
assert nb.count('focusMostVisiblePageForInsertion()') >= 3
assert 'guard scrollView === fingerScrollView, !ownedApplyingFrame, !syncingFingerScrollView else { return }' in nb
assert 'min(docMaxX, rightMarginXDoc)' in z
assert 'autoAdvancePreviewFraction = 0.35 * visibleFraction' in z
assert 'rightMarginLineLayer.lineDashPattern' not in z
assert 'rightMarginHandleIconView.image' in z
assert 'zoomViewPanel.updateReturnLines(' in nb
assert 'lowerReturnLines.path = path.cgPath' in z
assert 'guard Thread.isMainThread else { return nil }' in nb
print('OK: V150 source contracts; no iPad runtime validation')
