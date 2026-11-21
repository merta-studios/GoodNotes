"""V30 source and asset regression contracts (not an iPad/Swift UIKit build).

Run with check_version.py, check_geometry.py, check_v28.py and check_v29.py.
"""
from pathlib import Path
import struct

root = Path(__file__).resolve().parent.parent
project = root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm"
sources = project / "Sources"
view = (sources / "NotebookView.swift").read_text()
settings = (sources / "PenSettingsViewController.swift").read_text()
preferences = (sources / "PenPreferences.swift").read_text()
dock = (sources / "PenDockView.swift").read_text()
model = (sources / "Stroke.swift").read_text()
selection = (sources / "SelectionGeometry.swift").read_text()
grain = (sources / "PencilGrain.swift").read_text()

assert int((root / "VERSION").read_text().strip()) >= 30
assert 'bundleIdentifier: "de.mertastudios.goodnotes.betav29"' in (project / "Package.swift").read_text()
assert 'goodnotes.lastDrawingTool' in view and 'newTool != .eraser && newTool != .lasso' in view
assert 'return saved == .eraser || saved == .lasso ? .fineliner : saved ?? .fineliner' in view
assert 'newTool == .lasso' in view and 'else { setFloatingHidden(!floatingHidden) }' in view
assert 'select(.fineliner, from: sender)' in view
assert 'JSONSerialization.jsonObject(with: saved)' in preferences
assert 'decoder.userInfo[PenFamilyOptions.familyCodingKey] = family' in preferences
assert 'decoder.decode(PenFamilyOptions.self, from: bytes)' in preferences
assert 'goodnotes.penSettingsV15' in preferences
assert 'try? c.decode(String.self, forKey: .activeKind)' in preferences
assert 'try? c.decode([String: PenSubtypeOptions].self, forKey: .subtypes)' in preferences

# The tapped lasso button has a visible departing counterpart; shrink only
# after it crosses the clipping boundary, never at the beginning of its slide.
assert 'lassoAdvancedButton.snapshotView(afterScreenUpdates: false)' in view
assert 'self.lassoDepartingButton?.center.x = actionOrigin.x - direction * travel' in view
assert 'keepSize: withinLasso && kind == .lassoAdvanced' in view
assert 'if kind == .lassoAdvanced { self.positionPopover(animated: true) }' in view

# Cut shapes store simplified REAL samples, not just a shorter grip index list.
assert 'let vertices = fromShape ? simplifiedFragment(segment, tolerance: 0.00055)' in model
assert 'piece.wasShapeFragment = fromShape' in model
assert 'if stroke.wasShapeFragment { return Array(stroke.samples.indices) }' in selection
assert 'source.wasShapeFragment && !source.isClosedFragment' in view
assert 'samples.remove(at: vertex)' in view and 'isClosedFragment = true' in view
assert 'ctx.closePath()' in view and 'ctx.fillPath()' in view
assert 'if stroke.isClosedFragment { return true }' in view
assert 'now - lastSelectionSnapTime > 0.32' in view

# Long press is armed independently of actual displacement, never above colors.
assert 'dockHold.minimumPressDuration' in view
assert 'dockHold.allowableMovement' in view
assert 'let threshold: CGFloat = 18' in view or 'let threshold: CGFloat = 24' in view
assert 'penDock.colorsScroll.bounds.contains(point)' in view
assert 'selectedTile.backgroundColor = .white' in view
assert '$0.userInterfaceStyle == .dark ? .white : .systemGray3' in dock
assert 'dock.rebuildColors()' in dock  # CAShapeLayer needs re-resolved CGColor.

# Type cards and the slider must keep their anchored content, not replace the
# whole scrolling page on a nib change. Keep the mm value in the same screen y.
assert 'button.heightAnchor.constraint(equalTo: button.widthAnchor)' in settings
assert 'family == .main ? 48 : 58' in settings
nib = settings.split('private func transitionNib(', 1)[1].split('private func transitionContent(', 1)[0]
assert 'self.stack.removeArrangedSubview(row)' in nib
assert 'self.buildNibOptions(options)' in nib
assert 'replacement = UIScrollView()' not in nib
assert 'let width: CGFloat = dragging ? 82 : 42' in settings
assert 'let height: CGFloat = dragging ? 110 : 42' in settings
assert 'self.dragging ? 24 : 8' in settings  # 110-24 == old 94-8.
assert 'appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0' in view
assert 'let rotateNib: Bool = penSettings.options(rotationFamily).reactToRotation' in view
assert 'previewOverlay.nibRoll = rotateNib ? -currentNibRoll : 0' in view

assert 'func random() -> CGFloat' in grain and 'let count' in grain
assert 'let major' in grain
assert 'PencilGrain.draw(in: ctx, at: center' in view
assert 'PencilGrain.draw(in: ctx, at: location' in view
assert 'PencilGrain.seed(x: nx, y: ny' in view
for variant in ('Black', 'Color', 'White'):
    svg = (root / f'Design/BlattwerkIcons/BWDrawShape{variant}.svg').read_text()
    assert 'M31 7 56 53H7Z' in svg  # G04 drawing triangle, not G01 shapes menu.
    png = (project / f'Resources/ToolIcons.xcassets/BWDrawShape{variant}.imageset/BWDrawShape{variant}.png').read_bytes()
    assert png[:8] == b'\x89PNG\r\n\x1a\n'
    assert struct.unpack('>II', png[16:24]) == (192, 192)
assert 'Normal/G04 `formen-werkzeug`' in (root / 'README.md').read_text()
print('OK: V30 interactions, fragments, settings, pencil texture and G04 icon source contracts')
