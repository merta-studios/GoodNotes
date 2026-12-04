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
struct UIScrollView { var zoomScale: Double = 1; var maximumZoomScale: Double = 8; var contentOffset = CGPoint() }
struct CADisplayLink { var timestamp: Double }
class Harness {
 var ownedNavigationActive = true, isPencilCanvasLocked = false, externalDropActive = false, ownedElasticPencilReturn = false
 var ownedMotionLastTime: Double = 0, ownedZoomVelocity: Double = 0, ownedTargetZoom: Double = 1
 var ownedVelocity = CGPoint(), ownedHasPinchAnchor = false, ownedPinchAnchorDocument = CGPoint()
 var effectiveMinimumZoom: Double = 1, effectiveMaximumZoom: Double = 4, fingerScrollView = UIScrollView()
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
// Pencil during a genuine overscroll must allow that spring to finish while
// suppressing ordinary in-range momentum on the other axis.
let pencil = Harness()
pencil.isPencilCanvasLocked = true
pencil.ownedElasticPencilReturn = true
pencil.fingerScrollView.contentOffset = CGPoint(x: 180, y: 20)
pencil.ownedVelocity = CGPoint(x: -20, y: 300)
for i in 0..<1200 {
    if !pencil.ownedNavigationActive { break }
    pencil.stepOwnedMotion(CADisplayLink(timestamp: Double(i + 1) / 120.0))
    precondition(abs(pencil.fingerScrollView.contentOffset.y - 20) < 0.000001)
}
precondition(!pencil.ownedNavigationActive)
precondition(abs(pencil.fingerScrollView.contentOffset.x - 100) < 0.2)
let normalPencil = Harness()
normalPencil.isPencilCanvasLocked = true
normalPencil.ownedVelocity = CGPoint(x: 100, y: 0)
normalPencil.stepOwnedMotion(CADisplayLink(timestamp: 1))
precondition(!normalPencil.ownedNavigationActive && normalPencil.fingerScrollView.contentOffset.x == 0)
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
// Compare the actual deceleration step at matched elapsed time, without hitting edges.
func glide(_ hz: Int) -> (Double, Double) {
    let g = Harness()
    g.ownedVelocity = CGPoint(x: 100, y: 0)
    g.ownedMotionLastTime = 1
    for i in 1...hz / 2 {
        g.stepOwnedMotion(CADisplayLink(timestamp: 1 + Double(i) / Double(hz)))
    }
    return (g.fingerScrollView.contentOffset.x, g.ownedVelocity.x)
}
let sixty = glide(60), oneTwenty = glide(120)
precondition(abs(sixty.0 - oneTwenty.0) < 0.000001)
precondition(abs(sixty.1 - oneTwenty.1) < 0.000001)
precondition(sixty.0 < 25 && sixty.1 < 20)
print("OK: Swift motion step settles pan and fixed-target over-zoom; 60/120 Hz glide agrees")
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
