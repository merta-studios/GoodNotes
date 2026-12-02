#!/usr/bin/env python3
"""V148 structural checks; these do not exercise UIKit or Metal on an iPad."""
from pathlib import Path
from check_v143 import check_swift_delimiters
root = Path(__file__).resolve().parent.parent
assert (root/'VERSION').read_text().strip() == '148'
app = root/'GoodNotesBetaV148.swiftpm'
nb = (app/'Sources/NotebookView.swift').read_text()
feature = (app/'Sources/ZoomViewFeature.swift').read_text()
for path in (app/'Sources').glob('*.swift'): check_swift_delimiters(path)
assert '(!isPencilCanvasLocked || ownedElasticPencilReturn)' in nb
assert 'if isZoomViewActive { syncZoomOverviewOverlay() }' in nb
assert 'if !self.zoomPanelGestureActive { self.endZoomAreaGesture() }' in nb
assert 'if !self.zoomOverviewGestureActive { self.endZoomAreaGesture() }' in nb
assert 'if zoomAreaGestureRect != nil { endZoomAreaGesture() }' in nb
assert 'renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true)' in nb
assert 'lastWrittenMaxXDoc >= activePageMaxX - min(0.002' in feature
assert 'guard Thread.isMainThread else { return nil }' in nb
print('OK: V148 source contracts and Swift delimiters; not an iPad runtime test')
