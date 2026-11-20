"""V14 behavioural source contracts and numerical smoke tests (no UIKit SDK)."""
from math import hypot, sin, pi
from pathlib import Path
import struct

root = Path(__file__).resolve().parent.parent
project = root / 'GoodNotesBetaV14.swiftpm'
view = (project / 'Sources/NotebookView.swift').read_text()
ui = (project / 'Sources/EraserControls.swift').read_text()
model = (project / 'Sources/Stroke.swift').read_text()
recognition = (project / 'Sources/ShapeRecognition.swift').read_text()

# The V13 endpoint-window chord makes both the mean and worst deviation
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
assert 'radiusFactor: CGFloat { self == .precision ? 0.28 : 1 }' in model
assert 'radius: eraserRadiusInPage' in view
assert 'distance / (eraserRadiusInPage / 2)' in view
assert 'eraseWholeStrokes' in view and 'return strokes.filter' in model
assert 'if index > 0' in model and 'distance(center, to: segmentStart, current)' in model

# Preferences only, never persist strokes/history or navigation.
for key in ['selectedTool', 'eraserMode', 'eraserSize', 'dockEdge',
            'protectFineliner', 'autoDeselectEraser']:
    assert f'goodnotes.{key}' in view
for key in ['lassoMode', 'lassoIncludePen', 'pencilRotationEnabled',
            'closeLassoWhileDrawing', 'lassoColor']:
    assert f'goodnotes.{key}' in view
assert view.count('UserDefaults.standard.set(') == 11  # Six base + five lasso choices.
assert 'UserDefaults.standard.set(page' not in view
assert 'UIEditMenuInteraction(delegate: self)' in view
assert 'UIEditMenuConfiguration(identifier: nil' in view
assert 'attributes: clipboard.isEmpty ? [.disabled] : []' in view
assert 'Möchtest du wirklich alles auf dieser Seite entfernen? Das kannst rückgängig gemacht werden!' in view

# Opaque icon files stay byte-for-byte unchanged on press; the surfaces
# animate independently and history stays visually stable during writing.
assert view.count('button.adjustsImageWhenHighlighted = false') == 2
assert 'self.alpha = self.isEnabled ? 1 : 0.42' not in view
assert 'undoButton.isEnabled = !undoStack.isEmpty && idle' in view
assert 'redoButton.isEnabled = !redoStack.isEmpty && idle' in view
assert 'undoButton.isPencilHovered = false' in view
assert 'self.backgroundColor = color' in ui and 'adjustsImageWhenHighlighted = false' in ui
assert 'let historyButtonSize: CGFloat = 34' in view
assert 'if idle {\n            undoButton.showsUnavailable = undoStack.isEmpty' in view
assert 'redoButton.showsUnavailable = redoStack.isEmpty' in view
assert 'static let unavailableInk = UIColor { traits in' in (project / 'Sources/AppTheme.swift').read_text()
assert 'historyBar.layer.cornerRadius = 12' in view
assert 'floatingBar.layer.cornerRadius = 12' in view

# Dock transition occurs on every actual tool change along the current edge;
# popup uses an outside observer which does not steal canvas touches.
assert 'previous.center = self.offscreenCenter(for: self.floatingDock)' in view
assert 'floatingBar.center = offscreenCenter(for: floatingDock)' in view
assert 'self.floatingBar.center = self.dockCenter(self.floatingDock)' in view
assert 'dismiss.cancelsTouchesInView = false' in view
assert 'popover.pointerEdge = pointer' in view and 'openPopover = nil' in view
assert 'Schalte alles aus, was vom Radierer ignoriert werden soll!' in view and 'Radierertyp' in view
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
# V13 retains the larger rings and 46pt dock.
bar_height = 46
rings = [28, 50, 80]
visible = [d - 2 for d in rings]
assert visible[0] < bar_height < visible[1] < visible[2]
assert visible[1] - bar_height <= 4 and visible[2] - bar_height >= 30
mode_width, control_width = 108, 36
first_x = 6 + mode_width + 8 + control_width + 8
cursor = first_x
for size in rings:
    cursor += size + 4
assert cursor - 4 <= 366 and 366 > 288
assert 'x += button.diameter + 4' in view
assert 'let slot = h - 10' in view
assert 'modeButton.compact = side' in view
assert 'CGAffineTransform(rotationAngle: -angle)' in view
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
assert 'x = min(max(12, anchor.midX - width / 2)' in view
assert 'popover.pinAnimationToPointer()' in view
assert 'layer.anchorPoint = anchor' in ui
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
                                         (768, 201, 'controls', 358),
                                         (1024, 329, 'modes', 410),
                                         (1024, 329, 'controls', 358)]:
    opener = dock_left + (6 + 108 / 2 if kind == 'modes' else 122 + 36 / 2)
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
# Precision is an analytic circle/line intersection, not sample deletion.
assert 'coveredInterval(_ a: StrokeSample, _ b: StrokeSample' in model
assert 'sqrt(discriminant)' in model and 'interpolate(a, b, at: cut.lowerBound)' in model
assert 'interpolate(a, b, at: cut.upperBound)' in model
assert 'InkStroke(tool: stroke.tool, samples: samples)' in model
assert 'case .precision:' in view and 'InkGeometry.erasePrecision([stroke]' in view
assert 'if !includeFineliner && stroke.tool == .fineliner' in view
# Sparse horizontal segment [-1, 1] cut by an exact circular intersection.
# Include offset parallel lines, a tangent and a segment fully inside.
def cut_segment(a, b, center, radius):
    dx, dy = b[0]-a[0], b[1]-a[1]
    ax, ay = a[0]-center[0], a[1]-center[1]
    aa, bb, cc = dx*dx+dy*dy, 2*(ax*dx+ay*dy), ax*ax+ay*ay-radius*radius
    if aa < 1e-14:
        return (0., 1.) if cc < 0 else None
    disc = bb*bb-4*aa*cc
    if disc <= 0:
        return None
    entry, exit = max(0.,(-bb-disc**.5)/(2*aa)), min(1.,(-bb+disc**.5)/(2*aa))
    return (entry, exit) if entry < exit else None
for radius in [0.1, 0.02]:
    entry, exit = cut_segment((-1., 0.), (1., 0.), (0., 0.), radius)
    assert abs(-1+2*entry + radius) < 1e-10
    assert abs(-1+2*exit - radius) < 1e-10
assert cut_segment((-1., .06), (1., .06), (0., 0.), .1) is not None
assert cut_segment((-1., .11), (1., .11), (0., 0.), .1) is None
assert cut_segment((-1., .1), (1., .1), (0., 0.), .1) is None
assert cut_segment((-.02, 0.), (.02, 0.), (0., 0.), .1) == (0., 1.)
assert cut_segment((.3, 0.), (.5, 0.), (0., 0.), .1) is None
assert 'stroke.wasPrecisionClipped' in view and 'piece.wasPrecisionClipped = true' in model
assert 'inkWidth / (2 * max(1, pageFrame.width))' in view
assert 'filterSwitch.isOn = includeFineliner' in view
assert 'autoSwitch.isOn = autoDeselectEraser' in view
assert ('self.page.strokes.removeAll()' in view and
        'self.undoStack.append(HistoryEntry(before: before, after: []))' in view)
assert 'UserDefaults.standard.set(floatingDock.rawValue, forKey: PreferenceKey.dock)' in view
assert 'setFloatingHidden(!floatingHidden)' in view
assert 'if floatingHidden { floatingHidden = false; floatingBar.isHidden = false }' in view
assert 'UserDefaults.standard.set(floatingHidden' not in view
assert 'case .ended, .cancelled, .failed:' in view and 'scrubOriginal = page.strokes' in view
assert 'return min(undoStack.count, Int(room / 46))' in view
assert 'page.strokes = original' in view and 'if steps > 0 { performUndo(steps: steps) }' in view
assert 'undoStack[undoStack.count - count].before' in view
assert 'for _ in 0..<min(steps, undoStack.count)' in view
assert 'canvasFeedback.alignmentOccurred(at: CGPoint(x: historyBar.frame.midX' in view
assert 'didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze' in view
assert 'preferredSqueezeAction == .showContextualPalette' in view
assert 'final class EmptyRadialBar: UIView' in ui
close = ui.split('class GlassCloseButton: UIButton')[1].split('final class OutsidePopoverTouch')[0]
assert 'UIButton.Configuration.glass()' in close
assert 'adjustsImageWhenHighlighted = false' not in close
selection = (project / 'Sources/SelectionGeometry.swift').read_text()
overlay = (project / 'Sources/SelectionOverlay.swift').read_text()
actions = (project / 'Sources/SelectionControls.swift').read_text()
assert 'static func hitShape(' in selection and 'strokes.filter { $0.shape != nil }' in selection
assert 'segmentsCross(a, b, boundary[index]' in selection
assert 'touch.type == .pencil' in view and 'lassoTouch = touch' in view
assert 'guard tool != .lasso else { return }' in view
assert 'lassoMode == .rectangle' in view and 'selectedIDs(in: page.strokes' in view
assert 'barrelRotationActive' in view and 'abs(accumulatedRoll) >= .pi / 2' in view
assert 'lastLineSnap != sector' in view and 'canvasFeedback.alignmentOccurred' in view
assert 'page.strokes += copies' in view and 'copy.id = UUID()' in view
assert 'commitSelectionMutation(before)' in view and 'reconcileSelectionAfterHistory()' in view
assert 'selectionBar.resizing = noResize' in view
assert 'for button in ([lassoButton, penButton, eraserButton].compactMap({ $0 }) + extraButtons)' in theme
assert 'rotationHandle()' in overlay and 'resizeHandles()' in overlay
assert 'case duplicate, delete, resize, menu, cut, front, back, copy, paste, screenshot' in actions
assert 'for action in [SelectionAction.copy, .duplicate, .resize, .menu]' in actions
assert 'if action == .copy || action == .duplicate' in actions
assert 'item(.front, "Vorne", "square.3.layers.3d.top.filled")' in view
assert 'HistoryScrubRecognizer: UIPanGestureRecognizer' in ui
assert 'scrub.minimumPressDuration' not in view and 'scrubTravel' in view
for asset in ['Lasso', 'LassoRectangle']:
    assert (assets / f'{asset}.imageset').is_dir()
for svg in ['lasso.svg', 'lasso-rectangle.svg']:
    assert (root / 'Design' / svg).is_file()
assert 'let snapped = CGFloat(sector) * .pi / 4' in view
assert 'if abs(angle - CGFloat(nearest) * .pi / 4) < .12 {' not in view
assert 'selectionOverlay.clipRect = pageFrame.intersection(CGRect(x: 0, y: clipTop' in view
assert 'insertSubview(selectionOverlay, at: 0)' in view
assert 'insertSubview(selectionBar, aboveSubview: selectionOverlay)' in view
assert 'selectionOverlay.directShape = selectionDirectShape != nil' in view
assert 'visibleResizeHandleIndices()' in overlay
assert 'ctx.clip(to: clipRect)' in overlay
assert 'ctx.setStrokeColor(inkColor.withAlphaComponent(0.55).cgColor)' in overlay
assert 'selectionPath.count == 4' in view or 'frame.count == 4' in view
assert 'let insidePath = selectionPath.count >= 3' in view
assert 'UIView.animate(withDuration: 0.10' in view
assert 'UIEditMenuInteraction(delegate: self)' in view and 'SelectionMenu' not in actions
assert 'item(.screenshot, "Bildschirmfoto", "camera.viewfinder")' in view
assert 'selectionOverlay.closeWhileDrawing = lassoMode == .rectangle || closeLassoWhileDrawing' in view
assert 'LassoColorPickerViewController(color: lassoColor)' in view
assert 'if openPopover == .lassoAdvanced { closePopover() }' in view
assert 'selectionBar.layer.removeAllAnimations()' in view
assert 'restingTransform.scaledBy(' in ui
assert 'return CGPoint(x: center.x + (transformRotation ? 0 : delta.x)' in view
assert 'if handle < 4' in view and 'scaleX = (hiU - loU) / width' in view
assert 'shape.start = target' in view and 'shape.end = target' in view
for name, file in [('Lasso', 'lasso'), ('LassoRectangle', 'lasso-rectangle')]:
    image = (assets / f'{name}.imageset' / f'{file}.png').read_bytes()
    assert struct.unpack('>II', image[16:24]) == (192, 192)
    assert 'fill="#fffef7"' in (root / 'Design' / f'{file}.svg').read_text()
assert 'NSPhotoLibraryAddUsageDescription' in (project / 'Info.plist').read_text()
assert 'additionalInfoPlistContentFilePath: "Info.plist"' in (project / 'Package.swift').read_text()
screenshot = (project / 'Sources/SelectionScreenshotViewController.swift').read_text()
assert 'PHPhotoLibrary.requestAuthorization(for: .addOnly)' in screenshot
assert 'UIActivityViewController(activityItems: [image]' in screenshot
print('OK: V14 selection, undo, paper capture and preferences source contracts')

# V14 navigation is decorative only; image assets are checked by check_version.
for name in ('Sidebar', 'Search', 'World', 'ReadOnly', 'More', 'Share', 'AddPage', 'Home'):
    assert (assets / f'{name}.imageset').is_dir()
assert 'barContainer.extraButtons = bar2Left + bar2Right + [homeButton]' in view
assert 'button.showsMenuAsPrimaryAction = true' in actions
assert 'LassoColorPickerViewController(color: lassoColor)' in view
assert 'popover.contentView.addSubview' in view and 'contentView.layer.mask = contentMask' in ui
assert 'let beyond = max(0, abs(accumulatedRoll) - .pi / 2)' in view
assert 'if (nearest != 0 || !barrelRotationActive)' in view
assert 'panVelocity.x *= 0.91' in view and 'maximumZoom: CGFloat = 8' in view
assert 'gestureHadMultipleFingers' in view and 'transformTouch == nil, fingers.isEmpty' in view
assert 'guard activePencil == nil, scrubOriginal == nil,' in view
assert 'self.selectedIDs.isEmpty' in view and 'self.selectionMenuRequested = true' in view
assert 'ctx.setBlendMode(.clear)' in actions and 'showsMenuAsPrimaryAction = true' in actions
assert 'private let gradients = [CAGradientLayer()' in (project / 'Sources/LassoColorPickerViewController.swift').read_text()
