#!/usr/bin/env python3
"""V147 source invariants; not a substitute for UIKit/iPad runtime tests."""
from pathlib import Path
import subprocess
import sys
from check_v143 import check_swift_delimiters
root = Path(__file__).resolve().parent.parent
version = (root / 'VERSION').read_text().strip()
assert version == '147'
app = root / f'GoodNotesBetaV{version}.swiftpm'
nb = (app / 'Sources/NotebookView.swift').read_text()
def section(a, b):
    i = nb.index(a)
    return nb[i:nb.index(b, i)]
layer = section('private final class PaperMotionLayer:', 'private final class PaperMotionHostView:')
display = section('    override func display() {\n        // Core Animation can invoke', '\n}\n\nprivate final class PaperMotionHostView:')
assert 'super.display()' in display
for forbidden in ['paperMotionDisplay(', 'displayTarget', 'presentation()', 'UIView', 'updateHoverCursor']:
    assert forbidden not in display, f'background display contains {forbidden}'
assert 'guard Thread.isMainThread else { return nil }' in layer
assert 'displayTarget = other.displayTarget' not in layer
coordinator = section('private final class PaperMotionCoordinator:', 'extension NotebookView: UIPencilInteractionDelegate')
assert 'link.add(to: .main, forMode: .common)' in coordinator
assert 'private func samplePresentation(_ link: CADisplayLink)' in coordinator
assert 'guard isAnimating, let presentation = layer.presentation() else { return }' in coordinator
assert 'DispatchQueue.main.async { [weak self] in self?.animationDidStop(anim, finished: flag) }' in coordinator
assert coordinator.count('stopPresentationLink()') >= 3
assert 'defer { canvasGeometryLayoutDepth -= 1 }' in nb
assert nb.count('!syncingFingerScrollView && canvasGeometryLayoutDepth == 0') == 4
assert 'if metalCanvasView.pageScreenFrame.width <= 1 || metalCanvasView.pageScreenFrame.height <= 1 {' in nb
for path in (app / 'Sources').glob('*.swift'):
    check_swift_delimiters(path)
subprocess.run([sys.executable, str(root / 'scripts/check_v146_regression.py')], check=True)
print('OK: V147 main-thread paper-motion and initial-layout source contracts; not a runtime test')
