"""Structural V38 regressions; the iOS SDK workflow compiles and runs geometry."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '38'
p = root / 'GoodNotesBetaV38.swiftpm/Sources'
view = (p / 'NotebookView.swift').read_text()
settings = (p / 'PenSettingsViewController.swift').read_text()
preferences = (p / 'PenPreferences.swift').read_text()
for text in ('positions.count >= 2 && canvasPinch == nil', 'let target: DrawingTool = .fineliner',
             'dockHoldCenter.x + dx * fraction', 'ShapeChains.contour(',
             'ShapeChains.snappingEndpoints(', 'FountainNib.sweptPath(',
             'guard tool != .lasso, preparedTool == nil', 'private func selectPrepared(',
             'case text, stickers, images, forms, note, laser',
             'UserDefaults.standard.set(kind.rawValue, forKey: "goodnotes.preparedTool")'):
    assert text in view, text
for text in ('var speedPressure = false', 'var fountainRotation = false',
             'decode(Bool.self, forKey: .speedPressure)',
             'decode(Bool.self, forKey: .fountainRotation)'):
    assert text in preferences, text
for text in ('Stärke nach Geschwindigkeit einstellen',
             'Nur mit kompatiblem Apple Pencil Pro', 'FountainNib.sweptPath(',
             'optionFeedback.selectionChanged()'):
    assert text in settings, text
assert 'min(42, max(5,' in (p / 'PencilGrain.swift').read_text()
assert 'previewQuality: true' in (p / 'PenDockView.swift').read_text()
assert (p / 'FountainNib.swift').exists()
assets = root / 'GoodNotesBetaV38.swiftpm/Resources/ToolIcons.xcassets'
for name in ('BWText', 'BWSticker', 'BWImages', 'BWFormsTool', 'BWNote', 'BWLaser'):
    for color in ('Color', 'Black', 'White'):
        assert (assets / f'{name}{color}.imageset' / f'{name}{color}.png').is_file()
print('OK: V38 interactions, shapes, nib, preferences, prepared-tool icons')
