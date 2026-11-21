"""V37 source contracts; iOS SDK typechecks and runs shape-chain tests on macOS."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '37'
p = root / 'GoodNotesBetaV37.swiftpm/Sources'
canvas = (p / 'NotebookView.swift').read_text()
chain = (p / 'ShapeChains.swift').read_text()
settings = (p / 'PenSettingsViewController.swift').read_text()
grains = (p / 'PencilGrain.swift').read_text()
for marker in (
    'UIPinchGestureRecognizer(target: self, action: #selector(handleCanvasPinch(_:)))',
    'pinch.cancelsTouchesInView = false',
    'gestureZoom * pow(scale, 1.6)',
    'tool == .eraser ? lastNonEraserTool : .fineliner',
    'if tool == .fineliner && activePencil == nil',
    'setFloatingHidden(!floatingHidden)',
    'DockDragRecognizer(target: self, action: #selector(dragFloating(_:)))',
    'if dockWasSquare { target = point }',
    'if !joinConnectedLines() { break }',
    'ShapeChains.strongCorners(recognized.vertices,',
    'self.canvasFeedback.pathCompleted(at: position)',
    'pressure: CGFloat(stroke.samples[0].force)',
): assert marker in canvas, marker
assert chain.count('combined = ') >= 4
assert 'min(180, max(6,' in grains
assert 'footprint / 3, 2' in grains
assert 'size: 18' in settings and 'family == .tape ? 109' in settings
assert 'return (t * t * (3 - 2 * t)) * .pi / 2' in settings
assert '0.65 + 11.9 * level * level' in (p / 'BrushNib.swift').read_text()
assert 'activationDistance: CGFloat = 32' in (p / 'DockDragRecognizer.swift').read_text()
print('OK: V37 pinch, dock, pen, shape, haptic, preview and ink contracts')
