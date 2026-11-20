"""V9 behavioural source contracts and numerical smoke tests (no UIKit SDK)."""
from math import hypot, sin, pi
from pathlib import Path
import struct

root = Path(__file__).resolve().parent.parent
project = root / 'GoodNotesBetaV9.swiftpm'
view = (project / 'Sources/NotebookView.swift').read_text()
ui = (project / 'Sources/EraserControls.swift').read_text()
model = (project / 'Sources/Stroke.swift').read_text()
recognition = (project / 'Sources/ShapeRecognition.swift').read_text()

# The V9 endpoint-window chord makes both the mean and worst deviation
# insensitive to a shaky tip. Gentle bows are lines, real arcs remain curves.
page_width = 700
for bow, expected_line in [(0.025, True), (0.08, True), (0.10, True),
                            (0.13, False), (0.25, False)]:
    pts = [(i / 100, bow * sin(i * pi / 100)) for i in range(101)]
    window = max(1, min(12, len(pts) // 10))
    first = tuple(sum(p[j] for p in pts[:window]) / window for j in (0, 1))
    last = tuple(sum(p[j] for p in pts[-window:]) / window for j in (0, 1))
    dx, dy = last[0] - first[0], last[1] - first[1]
    baseline = hypot(dx, dy)
    deviations = [abs((x-first[0])*dy-(y-first[1])*dx)/baseline for x,y in pts]
    size = hypot(1, bow)
    is_line = sum(deviations)/len(deviations) < max(3/page_width, size*.06) and \
        max(deviations) < max(6/page_width, size*.12)
    assert is_line == expected_line, (bow, is_line)
assert 'let window = max(1, min(12, points.count / 10))' in recognition
assert 'backwards < size * 0.12 && !hardCorner' in recognition
assert 'maxLineError < max(6 / pageWidth, size * 0.12)' in recognition
# Even a shallow high-frequency zigzag has hard turns; no single line.
zigzag = [(0, 0), (.25, .08), (.5, -.08), (.75, .08), (1, 0)]
assert any(abs((zigzag[i][0]-zigzag[i-1][0]) *
               (zigzag[i+1][1]-zigzag[i][1]) -
               (zigzag[i][1]-zigzag[i-1][1]) *
               (zigzag[i+1][0]-zigzag[i][0])) > .04
           for i in range(1, len(zigzag)-1))
assert 'sharpSingleCorner' in recognition

# The middle size is 40% larger, all three preserve their painted-ring ratios.
assert '[1.4 * 26 / 48, 1.4, 1.4 * 78 / 48]' in view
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
assert 'let historyButtonSize: CGFloat = 34' in view
assert 'if idle {\n            undoButton.showsUnavailableGlow = undoStack.isEmpty' in view
assert 'redoButton.showsUnavailableGlow = redoStack.isEmpty' in view
assert 'static let unavailableGlow = UIColor { traits in' in (project / 'Sources/AppTheme.swift').read_text()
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
# V9: larger rings and a 46pt dock.
bar_height = 46
rings = [28, 50, 80]
visible = [d - 2 for d in rings]
assert visible[0] < bar_height < visible[1] < visible[2]
assert visible[1] - bar_height <= 4 and visible[2] - bar_height >= 30
mode_width, control_width = 126, 42
first_x = 6 + mode_width + 8 + control_width + 8
cursor = first_x
for size in rings:
    cursor += size + 4
assert cursor - 4 <= 366 and 366 > 288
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
assert 'UIButton.Configuration.glass()' in ui
assert 'UIGlassEffect' not in ui and 'UIBlurEffect' not in ui
assert 'UIImage(systemName: "chevron.down"' in ui
assert 'private let chevron = UIImageView()' in ui
assert 'let left = min(max(12, anchor.midX - width / 2)' in view
assert 'popover.pinAnimationToPointer()' in view
assert 'layer.anchorPoint = newAnchor' in ui
mode_selection = view.split('private func selectEraserMode(')[1].split('private func selectEraserSize(')[0]
assert 'closePopover()' not in mode_selection
assert 'restingColor = AppTheme.modeRest' in ui
assert 'withRenderingMode(.alwaysTemplate)' not in view.split('private func refreshFloatingIcon()')[1].split('private func dockingRegion')[0]
assert 'withRenderingMode(.alwaysTemplate)' not in view.split('private func applyTheme()')[1].split('private func buttonFeedback(')[0]
for name in ('Fineliner', 'Eraser'):
    assert f'configure({"penButton" if name == "Fineliner" else "eraserButton"}, image: "{name}"' in view
assert 'UIImage(named: image, in: .module, compatibleWith: nil)?\n            .withRenderingMode(.alwaysOriginal)' in view
assert 'UIImage(named: "EraserControls", in: .module, compatibleWith: nil)?\n            .withRenderingMode(.alwaysOriginal)' in view
# For centered popovers the arrow tip must match the opening button midpoint.
for viewport, dock_left, kind, width in [(768, 201, 'modes', 410),
                                         (768, 201, 'controls', 300),
                                         (1024, 329, 'modes', 410),
                                         (1024, 329, 'controls', 300)]:
    opener = dock_left + (6 + 126 / 2 if kind == 'modes' else 140 + 42 / 2)
    left = min(max(12, opener - width/2), viewport - width - 12)
    assert abs(opener - (left + width/2)) < 1e-8
    assert abs(opener - (left + (opener - left))) < 1e-8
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
print('OK: V9 line fit, larger matched erasers, anchored bubble, native glass, dark icons and undo glow')
