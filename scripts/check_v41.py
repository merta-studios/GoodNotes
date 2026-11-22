"""V41 source-level invariants only; iPad/Pencil interaction still needs testing."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '41'
sources = root / 'GoodNotesBetaV41.swiftpm/Sources'
view = (sources / 'NotebookView.swift').read_text()
switch = (sources / 'EraserControls.swift').read_text()
chains = (sources / 'ShapeChains.swift').read_text()
palette = (sources / 'PenPaletteViewController.swift').read_text()
assert 'final class PencilSwitch: UIControl' in switch
assert 'PencilSwitch: UISwitch' not in switch
assert 'sendActions(for: .valueChanged)' in switch
assert 'tactile.impactOccurred()' in switch
assert 'if tool == .fineliner && preparedTool == nil && activePencil == nil' in view
assert 'select(.fineliner, from: sender)' in view
assert 'lastNonEraserTool = newTool' in view
assert 'UserDefaults.standard.set(newTool.rawValue, forKey: PreferenceKey.lastDrawingTool)' in view
assert 'let threshold: CGFloat = 32' in view
assert 'dockHoldOrigin = dockTouchOrigin' in view
assert 'self.floatingBar.center = target' in view
assert 'guard pageWidth > 0, shape.kind == .polyline' in chains
assert 'current.kind == .polyline' in view and 'previous.kind == .polyline' in view
assert 'shape.end = tool == .drawShape ? (anchor ?? candidate) : candidate' in view
assert 'stroke.tool == targetFamily.drawingTool' in view
assert 'targetFamily != .tape' in view
assert 'showPenPalette(for: selectedStrokes.last.map' in view
assert 'self.penSettings.edit(family)' in view
assert 'window.addSubview(bubble)' in palette
assert 'private final class LaserOverlay: UIView' in view
assert 'laserOverlay.marks.append' in view
assert 'laserExpiry = Timer.scheduledTimer(withTimeInterval: 3' in view
assert 'page.strokes.append(InkStroke(tool: .laser' not in view
print('OK: V41 source invariants; NOT an iPad behavior test')
