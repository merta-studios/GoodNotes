#!/usr/bin/env python3
"""Regression contracts only; cannot validate UIKit/Metal on iPad."""
from pathlib import Path
from check_v143 import check_swift_delimiters
root = Path(__file__).resolve().parent.parent
assert (root/'VERSION').read_text().strip() == '149'
app = root/'GoodNotesBetaV149.swiftpm/Sources'
nb=(app/'NotebookView.swift').read_text()
mp=(app/'MultiPageDocument.swift').read_text()
zoom=(app/'ZoomViewFeature.swift').read_text()
for path in app.glob('*.swift'): check_swift_delimiters(path)
begin=nb[nb.index('    private func beginOwnedNavigation()'):nb.index('    private func applyOwnedFrame(')]
assert begin.index('fingerScrollView.layoutIfNeeded()') < begin.index('ownedRebasePan()')
assert 'adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)' in begin
assert 'fingers.isEmpty && !ownedNavigationActive' in nb
switch=nb[nb.index('    private func switchActivePage('):nb.index('    private func insertNewPages(')]
assert 'if activePaperTemplateView.template != newTemplate' in switch
assert 'oldTemplateView.removeFromSuperview()' in switch
assert 'outgoingSlot.setTemplateWithoutStaleTiles(outgoingTemplate)' in switch
assert 'slot.setTemplateWithoutStaleTiles(template)' in nb
assert 'func setTemplateWithoutStaleTiles(' in mp and 'old.removeFromSuperview()' in mp
assert 'bluePreviewContainer.layer.borderColor = UIColor.systemGreen.cgColor' in zoom
assert 'blueTintOverlay.backgroundColor = UIColor.systemGreen.withAlphaComponent' in zoom
assert 'bluePreviewCloseButton.hoverSurfaceColor = UIColor.systemGreen' in zoom
print('OK: V149 source contracts and Swift delimiters; no iPad runtime validation')
