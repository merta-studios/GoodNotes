#!/usr/bin/env python3
"""Compile and run V142's actual scalar physics functions, independent of UIKit.

Uses native `swift` when available, or the WASM compiler and SDK passed in
SWIFT_WASM_COMPILER and SWIFT_WASM_SDK. This is NOT an iOS app/runtime test.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
version = (root / 'VERSION').read_text().strip()
source = (root / f'GoodNotesBetaV{version}.swiftpm/Sources/NotebookView.swift').read_text()

def extract(start, end):
    i = source.index(start)
    return source[i:source.index(end, i)].replace('private func ', 'func ')

helpers = extract('    private func ownedRubber(', '    private func ownedRebasePan()')
spring = extract('    private func ownedSpring(', '    @objc private func stepOwnedMotion(')
zoom = extract('    private func rubberBandZoom(', '    private func rubberBand(_ point:')
pinch = extract('    private func ownedPinchOffset(', '    @objc private func handleOwnedPinch(')
wasm = bool(os.environ.get('SWIFT_WASM_COMPILER'))
imports = 'import WASILibc\ntypealias CGFloat = Double\nstruct CGPoint { var x: CGFloat; var y: CGFloat }\n' if wasm else 'import Foundation\n'
test = imports + 'final class MathProbe {\n    var effectiveMinimumZoom: CGFloat = 1\n    var effectiveMaximumZoom: CGFloat = 4\n' + helpers + spring + zoom + pinch + '''
}
let p = MathProbe()
let values: [CGFloat] = [-500, -100, -1, 0, 1, 100, 500]
for x in values {
    let y = p.ownedRubber(x, target: 0, dimension: 800)
    let x2 = p.ownedUnrubber(y, target: 0, dimension: 800)
    precondition(abs(x - x2) < 0.000001)
    if x != 0 {
        let h: CGFloat = 0.00001
        let numerical = (p.ownedRubber(x + h, target: 0, dimension: 800) - y) / h
        let analytical = p.ownedRubberVelocity(1, raw: x, target: 0, dimension: 800)
        precondition(abs(numerical - analytical) < 0.00001)
    }
}
let zoomValues: [CGFloat] = [0.5, 0.75, 0.99, 1, 2, 4, 4.1, 4.5, 7]
for rawZoom in zoomValues {
    let displayed = p.rubberBandZoom(rawZoom)
    let restored = p.unRubberBandZoom(displayed)
    precondition(abs(rawZoom - restored) < 0.000001)
}
// Upper rubberband is proportional to maximum zoom, lower curve unchanged.
p.effectiveMaximumZoom = 20
let upper = p.rubberBandZoom(22)
precondition(abs(upper - (20 + 6.0 * 2 / 8.0)) < 0.000001)
precondition(abs(p.unRubberBandZoom(upper) - 22) < 0.000001)
precondition(abs(p.rubberBandZoom(0.8) - (1 - 0.28 * 0.2 / 0.48)) < 0.000001)
precondition(abs(p.rubberBandZoom(20.000001) - 20.000001) < 0.00000001)
p.effectiveMaximumZoom = 4
// A stationary centroid must keep the same document point, including when
// zoom crosses the 1.02 boundary where the legal horizontal range changes.
let center = CGPoint(x: 430, y: 600)
let initialOffset = CGPoint(x: -75, y: 30)
let anchor = CGPoint(x: initialOffset.x + center.x, y: initialOffset.y + center.y)
for zoom in [1.0, 1.019, 1.02, 1.021, 1.1, 4.1] as [CGFloat] {
    let offset = p.ownedPinchOffset(anchor: anchor, center: center, zoom: zoom)
    precondition(abs((offset.x + center.x) / zoom - anchor.x) < 0.000001)
    precondition(abs((offset.y + center.y) / zoom - anchor.y) < 0.000001)
}
var x1: CGFloat = 90, v1: CGFloat = -20
var x2: CGFloat = x1, v2: CGFloat = v1
for _ in 0..<60 { p.ownedSpring(&x1, velocity: &v1, target: 0, dt: 1.0 / 60.0) }
for _ in 0..<120 { p.ownedSpring(&x2, velocity: &v2, target: 0, dt: 1.0 / 120.0) }
precondition(abs(x1 - x2) < 0.000001 && abs(v1 - v2) < 0.000001)
precondition(abs(x1) < 0.1 && abs(v1) < 1)
print("OK: Swift pan/zoom rubber band, inverses, release velocity and 60/120 Hz spring")
'''
with tempfile.TemporaryDirectory() as d:
    f = Path(d) / 'motion.swift'
    f.write_text(test)
    if wasm:
        sdk = os.environ['SWIFT_WASM_SDK']
        cmd = [os.environ['SWIFT_WASM_COMPILER'], '--sdk', sdk, '--module-name', 'Motion',
               '-o', str(Path(d) / 'motion.wasm'), '--run', str(f)]
    else:
        swift = shutil.which('swift')
        if not swift:
            raise SystemExit('Swift compiler missing; set SWIFT_WASM_COMPILER and SWIFT_WASM_SDK')
        cmd = [swift, str(f)]
    subprocess.run(cmd, check=True)
