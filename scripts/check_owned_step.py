#!/usr/bin/env python3
"""Run the actual Swift release-step against a mock viewport; not an iOS test."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
version = (root / 'VERSION').read_text().strip()
s = (root / f'GoodNotesBetaV{version}.swiftpm/Sources/NotebookView.swift').read_text()
a = s.index('    private func ownedSpring(')
b = s.index('    func viewForZooming(', a)
snippet = s[a:b].replace('@objc ', '').replace('private func ', 'func ')
prefix = '''#if canImport(WASILibc)
import WASILibc
#elseif canImport(Darwin)
import Darwin
#else
import Glibc
#endif
typealias CGFloat = Double
typealias CFTimeInterval = Double
struct CGPoint { var x: Double = 0; var y: Double = 0; static let zero = CGPoint() }
struct UIScrollView { var zoomScale: Double = 1; var contentOffset = CGPoint() }
struct CADisplayLink { var timestamp: Double }
class Harness {
 var ownedNavigationActive = true, isPencilCanvasLocked = false, externalDropActive = false
 var ownedMotionLastTime: Double = 0, ownedZoomVelocity: Double = 0, ownedTargetZoom: Double = 1
 var ownedVelocity = CGPoint(), ownedHasPinchAnchor = false, ownedPinchAnchorDocument = CGPoint()
 var effectiveMaximumZoom: Double = 4, fingerScrollView = UIScrollView()
 func stopOwnedMotion() { ownedNavigationActive = false }
 func ownedLimits(_ z: Double, _ p: CGPoint) -> CGPoint { CGPoint(x: min(100,max(-100,p.x)), y: min(100,max(-100,p.y))) }
 func applyOwnedFrame(offset: CGPoint, zoom: Double) { fingerScrollView.contentOffset = offset; fingerScrollView.zoomScale = zoom }
 func finishMetalCompositingNavigation() {}
 func adoptFingerScrollViewState(_ scroll: UIScrollView, allowsHighResolutionRefresh: Bool) {}
 func settleFingerScrollViewInsets(animated: Bool) {}
 func restoreSelectionAfterNavigationIfSettled() {}
 func activateCenteredVisiblePageIfIdle() {}
 func scheduleIdleHighResFocusSync(delay: Double) {}
'''
suffix = '''
}
let h = Harness()
h.fingerScrollView.contentOffset = CGPoint(x: 180, y: 50)
h.ownedVelocity = CGPoint(x: -30, y: 200)
for i in 0..<1200 {
    if !h.ownedNavigationActive { break }
    h.stepOwnedMotion(CADisplayLink(timestamp: Double(i) / 120.0))
}
precondition(!h.ownedNavigationActive)
precondition(h.fingerScrollView.contentOffset.x <= 100)
precondition(h.fingerScrollView.contentOffset.y <= 100)
let z = Harness()
z.ownedTargetZoom = 4
z.fingerScrollView.zoomScale = 4.25
z.fingerScrollView.contentOffset = CGPoint(x: 60, y: 40)
z.ownedZoomVelocity = 0.5
z.ownedHasPinchAnchor = true
z.ownedPinchAnchorDocument = CGPoint(x: 50, y: 20)
var last = z.fingerScrollView.zoomScale
for i in 0..<1200 {
    if !z.ownedNavigationActive { break }
    z.stepOwnedMotion(CADisplayLink(timestamp: Double(i) / 120.0))
    precondition(abs(z.fingerScrollView.zoomScale - last) < 0.05)
    last = z.fingerScrollView.zoomScale
}
precondition(!z.ownedNavigationActive)
precondition(abs(z.fingerScrollView.zoomScale - 4) < 0.00001)
print("OK: Swift motion step settles pan and fixed-target over-zoom with mock viewport")
'''
with tempfile.TemporaryDirectory() as d:
    f = Path(d) / 'step.swift'
    f.write_text(prefix + snippet + suffix)
    compiler = os.environ.get('SWIFT_WASM_COMPILER')
    if compiler:
        cmd = [compiler, '--sdk', os.environ['SWIFT_WASM_SDK'], '--module-name', 'Step',
               '-o', str(Path(d) / 'step.wasm'), '--run', str(f)]
    else:
        swift = shutil.which('swift')
        if not swift:
            raise SystemExit('Swift compiler missing; set SWIFT_WASM_COMPILER and SWIFT_WASM_SDK')
        cmd = [swift, str(f)]
    subprocess.run(cmd, check=True)
