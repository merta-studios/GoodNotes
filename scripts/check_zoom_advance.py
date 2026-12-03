#!/usr/bin/env python3
"""Execute the actual zoom auto-advance Swift decision logic, not an iOS test."""
import os, subprocess, tempfile
from pathlib import Path
root=Path(__file__).resolve().parent.parent
v=(root/'VERSION').read_text().strip()
s=(root/f'GoodNotesBetaV{v}.swiftpm/Sources/ZoomViewFeature.swift').read_text()
a=s.index('    mutating func updateAutoAdvanceAfterStroke(')
b=s.index('    mutating func commitAutoAdvanceJump(', a)
fn=s[a:b]
src='''
#if canImport(WASILibc)
import WASILibc
#elseif canImport(Darwin)
import Darwin
#else
import Glibc
#endif
typealias CGFloat = Double
struct CGPoint { var x:Double; var y:Double }
struct CGSize { var width:Double; var height:Double }
struct CGRect {
 var origin:CGPoint; var size:CGSize
 init(x:Double,y:Double,width:Double,height:Double) { origin=CGPoint(x:x,y:y); size=CGSize(width:width,height:height) }
 var minX:Double { origin.x }; var minY:Double { origin.y }; var maxX:Double { origin.x+size.width }
 var width:Double {size.width}; var height:Double {size.height}
}
struct ZoomViewState {
 static let edgeOverhangFraction:Double = 0.75  // V151 (#2), mirrors ZoomViewFeature
 var zoomRectDoc=CGRect(x:0.6,y:0.2,width:0.3,height:0.15)
 var autoAdvanceEnabled=true, autoAdvancePreviewActive=false, autoAdvanceIsNextLine=false
 var autoAdvanceTargetXDoc:Double=0, autoAdvanceTargetYDoc:Double=0, marginXDoc:Double=0, autoAdvancePreviewFraction:Double=0.35
 func canShiftRight(docMaxX:Double)->Bool { zoomRectDoc.maxX < docMaxX + zoomRectDoc.width * Self.edgeOverhangFraction - 0.002 }
 func effectiveReturnLineStepNorm(docWidthMM:Double, automaticStep:Double?)->Double { 0.1 }
''' + fn + '''
}
var a=ZoomViewState()
precondition(a.updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc:0.86, activePageMinX:0, activePageMaxX:1, docHeightNorm:2))
precondition(!a.autoAdvanceIsNextLine && a.autoAdvanceTargetYDoc == 0.2)
var b=ZoomViewState()
b.zoomRectDoc=CGRect(x:0.75,y:0.2,width:0.3,height:0.15)
precondition(b.updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc:0.95, activePageMinX:0, activePageMaxX:1, docHeightNorm:2))
precondition(b.autoAdvanceIsNextLine && b.autoAdvanceTargetYDoc > 0.2)
precondition(abs(b.autoAdvancePreviewFraction - 0.35 * (0.25 / 0.3)) < 0.000001)
var before=ZoomViewState()
before.zoomRectDoc=CGRect(x:0.75,y:0.2,width:0.3,height:0.15)
precondition(!before.updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc:0.80, activePageMinX:0, activePageMaxX:1, docHeightNorm:2))
var narrow=ZoomViewState()
narrow.zoomRectDoc=CGRect(x:0.90,y:0.2,width:0.3,height:0.15)
precondition(narrow.updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc:0.96, activePageMinX:0, activePageMaxX:1, docHeightNorm:2))
precondition(narrow.autoAdvanceIsNextLine && narrow.autoAdvancePreviewFraction < b.autoAdvancePreviewFraction)
var line=ZoomViewState()
line.zoomRectDoc=CGRect(x:0.5,y:0.2,width:0.3,height:0.15)
precondition(line.updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc:0.65, activePageMinX:0, activePageMaxX:0.75, docHeightNorm:2))
precondition(line.autoAdvanceIsNextLine)
var c=ZoomViewState()
c.zoomRectDoc=CGRect(x:0.75,y:0.2,width:0.3,height:0.15)
precondition(c.updateAutoAdvanceAfterStroke(lastWrittenMaxXDoc:1, activePageMinX:0, activePageMaxX:1, docHeightNorm:2))
precondition(c.autoAdvanceIsNextLine && c.autoAdvanceTargetYDoc > 0.2)
print("OK: actual Swift blue-preview continuation and next-line decisions")
'''
with tempfile.TemporaryDirectory() as d:
 f=Path(d)/'advance.swift';f.write_text(src)
 compiler=os.environ.get('SWIFT_WASM_COMPILER')
 if compiler: cmd=[compiler,'--sdk',os.environ['SWIFT_WASM_SDK'],'--module-name','Advance','-o',str(Path(d)/'advance.wasm'),'--run',str(f)]
 else: cmd=['swift',str(f)]
 subprocess.run(cmd,check=True)
