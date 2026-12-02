#!/usr/bin/env python3
"""Run actual Zoom View rubber-band/inverse Swift math with a mocked viewport (not iOS)."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
version = (root / 'VERSION').read_text().strip()
nb = (root / f'GoodNotesBetaV{version}.swiftpm/Sources/NotebookView.swift').read_text()
feature = (root / f'GoodNotesBetaV{version}.swiftpm/Sources/ZoomViewFeature.swift').read_text()
def extract(source, start, end):
    i = source.index(start)
    return source[i:source.index(end, i)].replace('private func ', 'func ')
rubber = extract(feature, '    func rubberBanded(', '    mutating func shiftHorizontal(')
zoom = extract(nb, '    private func zoomAreaWidthLimits()', '    private func beginZoomAreaGesture(')
resize = extract(nb, '    private func viewportPanForResize(', '    private func syncFingerScrollViewGeometry(')
spring = extract(nb, '    private func ownedSpring(', '    @objc private func stepOwnedMotion(')
step = extract(nb, '    @objc private func stepZoomAreaSettle(', '    // MARK: - V107 (#4):').replace('@objc ', '')
clamp = extract(feature, '    mutating func clamp(aspect:', '    mutating func clampMarginLine(')
source = '''
import WASILibc
typealias CGFloat = Double
struct CGPoint { var x: Double; var y: Double }
struct CGSize { var width: Double; var height: Double }
struct CGRect {
 var origin: CGPoint; var size: CGSize
 init(x: Double,y: Double,width: Double,height: Double) { origin = CGPoint(x:x,y:y); size = CGSize(width:width,height:height) }
 var minX: Double { origin.x }; var minY: Double { origin.y }
 var width: Double { size.width }; var height: Double { size.height }
 var midX: Double { minX + width / 2 }; var midY: Double { minY + height / 2 }
}
struct CADisplayLink { var timestamp: Double }
struct ZoomViewState {
 var zoomRectDoc = CGRect(x:0.2,y:0.2,width:0.3,height:0.15)
 mutating func clampMarginLine(docMinX: Double, docMaxX: Double) {}
 static let minBoxWidthNorm: Double = 0.10
 static let maxBoxWidthNorm: Double = 0.92
 static let edgeOverhangFraction: Double = 0.5
''' + rubber + clamp + '''
}
final class Probe {
 var zoomDocBoundsX: (minX: Double, maxX: Double) = (0,1)
 var zoomDocHeightNorm: Double = 2
 var zoomAreaAspect: Double = 2
 var zoomAreaPinchAnchor = CGPoint(x: 0.3, y: 0.6)
 var zoomViewState = ZoomViewState()
 var zoomNavigationPencilLocked = false
 var zoomAreaSettleTarget: CGRect? = nil
 var zoomAreaSettleVelocity = CGPoint(x:0,y:0)
 var zoomAreaSettleWidthVelocity: Double = 0
 var zoomAreaSettleLastTime: Double = 0
 func stopZoomAreaSettle() { zoomAreaSettleTarget = nil }
 func syncZoomOverviewOverlay() {}
 func syncZoomAreaProjection(forceCommitted: Bool, allowsHighResolutionRefresh: Bool) {}
''' + zoom + spring + step + resize + '''
}
let p = Probe()
for w in [0.08, 0.10, 0.2, 0.92, 1.3] {
 for x in [-0.4, 0.0, 0.35, 1.0] {
   let raw = CGRect(x:x,y:0.3,width:w,height:w/2)
   let visible = p.displayedZoomAreaRect(raw)
   let back = p.rawZoomAreaRect(from:visible, anchor:p.zoomAreaPinchAnchor)
   precondition(abs(back.width - raw.width) < 0.000001)
   precondition(abs(back.minX - raw.minX) < 0.000001)
   precondition(abs(back.minY - raw.minY) < 0.000001)
   let again = p.displayedZoomAreaRect(back)
   precondition(abs(again.minX-visible.minX) < 0.000001)
 }
}
let below = p.displayedZoomAreaRect(CGRect(x:0.3,y:0.3,width:0.09999999,height:0.049999995))
let above = p.displayedZoomAreaRect(CGRect(x:0.3,y:0.3,width:0.10000001,height:0.050000005))
precondition(abs(below.width-above.width)<0.000001)
func settle(_ hz: Int) -> CGRect {
 let p = Probe()
 p.zoomViewState.zoomRectDoc = CGRect(x:-0.4,y:0.3,width:0.08,height:0.04)
 p.zoomAreaSettleTarget = CGRect(x:-0.05,y:0.3,width:0.1,height:0.05)
 p.zoomAreaSettleLastTime = 1
 for i in 1...hz*3 {
   if p.zoomAreaSettleTarget == nil { break }
   p.stepZoomAreaSettle(CADisplayLink(timestamp:1 + Double(i)/Double(hz)))
 }
 precondition(p.zoomAreaSettleTarget == nil)
 let r = p.zoomViewState.zoomRectDoc
 precondition(abs(r.width - 0.1) < 0.0001)
 precondition(r.minX >= -0.05001)
 return r
}
let writing = Probe()
writing.zoomNavigationPencilLocked = true
writing.zoomViewState.zoomRectDoc = CGRect(x:-0.4,y:0.3,width:0.1,height:0.05)
writing.zoomAreaSettleTarget = CGRect(x:-0.05,y:0.3,width:0.1,height:0.05)
writing.zoomAreaSettleVelocity = CGPoint(x:0, y:2)
for i in 0..<1200 {
 if writing.zoomAreaSettleTarget == nil { break }
 writing.stepZoomAreaSettle(CADisplayLink(timestamp:Double(i+1)/120.0))
 precondition(abs(writing.zoomViewState.zoomRectDoc.minY - 0.3) < 0.000001)
}
precondition(writing.zoomAreaSettleTarget == nil)
let page = CGRect(x:50,y:1200,width:450,height:630)
let anchor = CGPoint(x:0.25,y:0.5)
let doc = CGSize(width:550,height:2400)
let pan = p.viewportPanForResize(anchor:anchor, page:page, docSize:doc, zoom:2)
precondition(abs((doc.width / 2 - pan.x / 2 - page.minX) / page.width - anchor.x) < 0.000001)
precondition(abs((doc.height / 2 - pan.y / 2 - page.minY) / page.height - anchor.y) < 0.000001)
let a = settle(60), b = settle(120)
precondition(abs(a.minX-b.minX) < 0.0001 && abs(a.width-b.width) < 0.0001)
print("OK: actual Zoom View Swift rubber-band/inverse, continuity, 60/120 Hz release and resize anchor")
'''
compiler = os.environ.get('SWIFT_WASM_COMPILER')
if not compiler: raise SystemExit('Set SWIFT_WASM_COMPILER and SWIFT_WASM_SDK')
with tempfile.TemporaryDirectory() as d:
    f = Path(d) / 'zoom.swift'; f.write_text(source)
    subprocess.run([compiler, '--sdk', os.environ['SWIFT_WASM_SDK'], '--module-name', 'ZoomTest', '-o', str(Path(d)/'zoom.wasm'), '--run', str(f)], check=True)
