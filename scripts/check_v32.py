"""V32 source contracts; cannot replace an iPad Swift/UIKit compiler build."""
from pathlib import Path
import re

root = Path(__file__).resolve().parent.parent
assert int((root / 'VERSION').read_text().strip()) >= 32
project = root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm"
view = (project / 'Sources/NotebookView.swift').read_text()
shape = (project / 'Sources/Stroke.swift').read_text()
settings = (project / 'Sources/PenSettingsViewController.swift').read_text()
marker = (project / 'Sources/MarkerNib.swift').read_text()
tape = (project / 'Sources/TapeNib.swift').read_text()
grain = (project / 'Sources/PencilGrain.swift').read_text()
palette = (project / 'Sources/PenPreferences.swift').read_text()

# Remove only the private original images, not the color values or icon assets.
for name in ('IMG_0631.jpeg', 'IMG_0632.jpeg'):
    assert not list(root.rglob(name)), f'Private screenshot remains in checkout: {name}'
assert 'Design/References/IMG_0631.jpeg' in (root / '.gitignore').read_text()
assert 'Design/References/IMG_0632.jpeg' in (root / '.gitignore').read_text()
standard = palette.split('static let standard: [String] = [', 1)[1].split(']', 1)[0]
pastel = palette.split('static let pastel: [String] = [', 1)[1].split(']', 1)[0]
assert len(re.findall(r'"[0-9A-F]{6}"', standard)) == 21
assert len(re.findall(r'"[0-9A-F]{6}"', pastel)) == 11

# The new V31 nested optional/map/overloaded-number expressions were broken
# into typed, separate operations without changing geometry or palette logic.
assert 'static func isClosedContour(_ stroke: InkStroke) -> Bool' in shape
assert 'let closed: Bool = isClosedContour(stroke)' in shape
assert 'if !InkGeometry.isClosedContour(stroke)' in view
assert 'let points: [CGPoint]' in view and 'points = smoothStroke(rawPoints)' in view
assert 'let rotationFamily: PenFamily = tool == .tape ? .tape : .marker' in view
assert 'let palette = penSettings.options(activePenFamily)' in view
assert 'preview.color = UIColor { trait in' in settings
assert 'let amplitude: CGFloat' in settings and 'points.reserveCapacity(37)' in settings
assert 'let result: Double' in settings and 'let stepCount: Double' in settings
assert 'let pencil: Bool' in settings
assert 'outline.reserveCapacity(24)' in marker and 'outline.reserveCapacity(24)' in tape
assert 'let baseCount: CGFloat' in grain and 'let count: Int' in grain
print('OK: V32 type-check simplification and private palette screenshot removal')
