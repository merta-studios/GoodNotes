"""V8 behavioural source contracts and numerical smoke tests (no UIKit SDK)."""
from math import hypot, sin, pi
from pathlib import Path
import struct

root = Path(__file__).resolve().parent.parent
project = root / 'GoodNotesBetaV8.swiftpm'
view = (project / 'Sources/NotebookView.swift').read_text()
ui = (project / 'Sources/EraserControls.swift').read_text()
model = (project / 'Sources/Stroke.swift').read_text()
recognition = (project / 'Sources/ShapeRecognition.swift').read_text()

# A shallow bow should meet BOTH line-fit limits; a proper curve should not.
page_width = 700
for bow, expected_line in [(0.008, True), (0.025, True), (0.13, False)]:
    pts = [(i / 100, bow * sin(i * pi / 100)) for i in range(101)]
    deviations = [abs(y) for _, y in pts]
    size = hypot(1, bow)
    is_line = sum(deviations) / len(deviations) < max(2 / page_width, size * 0.032) and \
        max(deviations) < max(4 / page_width, size * 0.065)
    assert is_line == expected_line, (bow, is_line)
assert 'maxLineError < max(4 / pageWidth, size * 0.065)' in recognition
assert 'sharpSingleCorner' in recognition

# The middle of the three sizes is exactly V6's eraser radius, all others
# interpolate more densely when erasing. Precision scales all three down.
assert '[0.55, 1, 1.8]' in view
assert 'radiusFactor: CGFloat { self == .precision ? 0.45 : 1 }' in model
assert 'radius: eraserRadiusInPage' in view
assert 'distance / (eraserRadiusInPage / 2)' in view
assert 'eraseWholeStrokes' in view and 'return strokes.filter' in model
assert 'if index > 0' in model and 'distance(center, to: segmentStart, current)' in model

# Preferences only, never persist strokes/history or navigation.
for key in ['selectedTool', 'eraserMode', 'eraserSize']:
    assert f'goodnotes.{key}' in view
assert view.count('UserDefaults.standard.set(') == 3
assert 'UserDefaults.standard.set(page' not in view

# Opaque icon files stay byte-for-byte unchanged on press; the surfaces
# animate independently and history stays visually stable during writing.
assert view.count('button.adjustsImageWhenHighlighted = false') == 2
assert 'self.alpha = self.isEnabled ? 1 : 0.42' not in view
assert 'undoButton.isEnabled = !undoStack.isEmpty && idle' in view
assert 'redoButton.isEnabled = !redoStack.isEmpty && idle' in view
assert 'undoButton.isPencilHovered = false' in view
assert 'self.backgroundColor = color' in ui and 'adjustsImageWhenHighlighted = false' in ui
assert 'let historyButtonSize: CGFloat = 25' in view
assert 'historyBar.layer.cornerRadius = 12' in view
assert 'floatingBar.layer.cornerRadius = 12' in view

# Dock transition occurs on every actual tool change along the current edge;
# popup uses an outside observer which does not steal canvas touches.
assert 'previous.center = self.offscreenCenter(for: self.floatingDock)' in view
assert 'floatingBar.center = offscreenCenter(for: floatingDock)' in view
assert 'self.floatingBar.center = self.dockCenter(self.floatingDock)' in view
assert 'dismiss.cancelsTouchesInView = false' in view
assert 'popover.pointsUp = below' in view and 'openPopover = nil' in view
assert 'Kommt bald.' in view and 'Radierertyp' in view
assert 'EraserMode.allCases.map' in view
assert 'isSelectedMode ? AppTheme.selected' in ui
assert 'UIImage(systemName: "xmark"' in ui

# The app icon was replaced, the source sketch removed; three original
# rasterized mode icons and the switch symbol have 3x resolution.
assets = project / 'Resources/ToolIcons.xcassets'
for name, png in [('EraserStandard', 'eraser-standard'),
                  ('EraserPrecision', 'eraser-precision'),
                  ('EraserStroke', 'eraser-stroke'),
                  ('EraserControls', 'eraser-controls')]:
    image = (assets / f'{name}.imageset' / f'{png}.png').read_bytes()
    assert image[:8] == b'\x89PNG\r\n\x1a\n'
    assert struct.unpack('>II', image[16:24]) == (192, 192)
    assert (root / 'Design' / f'{png}.svg').is_file()
app = (assets / 'AppIcon.appiconset/AppIcon.png').read_bytes()
assert struct.unpack('>II', app[16:24]) == (1024, 1024)
assert not (root / 'Design/BarCornerReference.jpeg').exists()
# V8: compact layout and actual diameters relative to the 34 pt dock.
bar_height = 34
rings = [31, 39, 57]
visible = [d - 2 for d in rings]
assert visible[0] < bar_height < visible[1] < visible[2]
assert visible[1] - bar_height <= 4 and visible[2] - bar_height >= 20
mode_width, control_width = 90, 30
first_x = 6 + mode_width + 8 + control_width + 8
cursor = first_x
for size in rings:
    cursor += size + 4
assert cursor - 4 <= 288 and 288 < 320
assert 'x += button.diameter + 4' in view
assert 'insertSubview(floatingBar, belowSubview: barContainer)' in view
assert 'insertSubview(previous, belowSubview: barContainer)' in view
assert 'snapshotView(afterScreenUpdates: false)' in view
assert 'floatingBar.layer.presentation()?.position' in view
assert 'outgoingBar?.removeFromSuperview()' in view
assert 'withDuration: 0.26' in view
assert 'if openPopover == kind' in view
assert 'source.convert(source.bounds, to: self).contains(point)' in view
assert 'popoverTitle.textAlignment = .center' in view
assert 'AppTheme.futuraDemi' in view and 'AppTheme.futuraDemi' in ui
assert 'buttonFeedback' in view and view.count('wasPencil:') >= 8
assert 'wasPressedByPencil' in ui and 'wasPressedByPencil' in view
assert 'restingColor = AppTheme.modeRest' in ui
assert 'UIGlassEffect(style: .regular)' in ui and 'UIBlurEffect(style: .systemMaterial)' in ui
theme = (project / 'Sources/AppTheme.swift').read_text()
assert 'static let modeRest = UIColor { traits in' in theme
assert 'traits.userInterfaceStyle == .dark' in theme
assert all(token in theme for token in ('static let surface', 'static let ink',
                                    'static let hover', 'static let pressed'))
assert 'AppTheme.surface' in view and 'AppTheme.surface' in ui
assert 'UIColor.white.setFill() // The sheet remains white' in view
assert 'AppTheme.checkerWhite' in ui and 'AppTheme.checkerGray' in ui
assert 'withRenderingMode(.alwaysOriginal)' in ui  # Colorful mode drawings stay colorful.
for name in ('eraser-standard', 'eraser-precision', 'eraser-stroke'):
    assert '<linearGradient' in (root / 'Design' / f'{name}.svg').read_text()
print('OK: V8 mode sizing, dark palette, Futura, toggles, actual glass fallback, haptics and layered dock')
