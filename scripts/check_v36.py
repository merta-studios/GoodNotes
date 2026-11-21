"""V36 regressions. The macOS iOS-SDK workflow provides the actual Swift check."""
from pathlib import Path
from hashlib import sha256

root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '36'
project = root / 'GoodNotesBetaV36.swiftpm'
canvas = (project / 'Sources/NotebookView.swift').read_text()
settings = (project / 'Sources/PenSettingsViewController.swift').read_text()
preferences = (project / 'Sources/PenPreferences.swift').read_text()
dock = (project / 'Sources/PenDockView.swift').read_text()
for marker in (
    'tool == .eraser ? lastNonEraserTool : .fineliner',
    'setFloatingHidden(!floatingHidden)',
    'UserDefaults.standard.set(newTool.rawValue, forKey: PreferenceKey.lastDrawingTool)',
    'let canDragInside = selectionDirectShape == nil || filledShape',
    'let reach = 25 / max(1, pageFrame.width)',
    'if snapped == nil && length > 0.001',
    'if width < 14 || height < 14 || width * height < 200',
    'let target = region == nil ? point',
    'pow(distance / previousDistance, 1.4)',
    'tapeRolls = [angle, angle]',
    'TapeNib.stabilizedRolls(rolls)',
    'BrushNib.sweptPath(points: points, widths: widths)',
):
    assert marker in canvas, marker
assert 'tapeRolls = [rolls[0], rolls[0]]' not in canvas
for marker in (
    'control = PencilSwitch(frame: CGRect(x: 250',
    'caption.text = "Deckkraft  \\(options.fillOpacity * 10)%"',
    'title("Sonstiges")',
    'if family == .pencil { preview(options, sizeIndex: index) }',
    'Noteworthy-Bold',
    'BrushNib.sweptPath(points: points, widths: widths)',
    'Dieses Feature funktioniert nur, wenn du einen Apple Pencil besitzt.',
):
    assert marker in settings, marker
assert 'else { fillOpacity = 0 }' in preferences
assert 'if family == .pencil {' in dock and 'PencilGrain.draw(in: ctx,' in dock
hashes = {
    'Color': 'b07d5a7e7b2ebc9fd5878a0299b2f1588e5f1906431bd6119217a6ccc71158ef',
    'Black': 'c0dcd95d20c3740e04cba0a0a88a825486a46bb637281b98ded5b10a08fe6272',
    'White': '58ca083b000da1201ae9fa7f7c0abdce399a7f1a7abbaa19bdc7628d04f18bcf',
}
for variant, expected in hashes.items():
    file = project / f'Resources/ToolIcons.xcassets/BWDrawShape{variant}.imageset/BWDrawShape{variant}.png'
    assert sha256(file.read_bytes()).hexdigest() == expected, variant
print('OK: V36 tool transitions, settings, drawing paths, and user-specified G01 icons')
