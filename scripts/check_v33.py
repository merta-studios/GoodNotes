"""V33 NotebookView regression checks; iPad UIKit type-check still required."""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
assert int((root / 'VERSION').read_text().strip()) >= 33
view = (root / f"GoodNotesBetaV{(root / 'VERSION').read_text().strip()}.swiftpm/Sources/NotebookView.swift").read_text()

# The old dock expression was a 3-way nested ternary around a map/max/optional
# fallback and CGSize initializer; it must remain separated into typed values.
assert 'private func dockSize(for edge: DockEdge) -> CGSize' in view
assert 'let candidate: CGFloat = PenDockView.preferredWidth(colorCount: colorCount)' in view
assert 'preferred = max(preferred, candidate)' in view
assert 'PenFamily.allCases.map { PenDockView.preferredWidth' not in view

# The V31 reversed/first(where:)/optional-id/firstIndex tape hit-test is now
# a back-to-front explicit loop. The returned index still toggles that tape.
assert 'private func tapeIndex(at point: CGPoint) -> Int?' in view
assert 'for index in page.strokes.indices.reversed()' in view
assert 'let radius: CGFloat = max(tapRadius, nibRadius)' in view
assert 'guard let index = tapeIndex(at: point) else { return false }' in view
assert 'page.strokes[index].appearance.tapeRevealed.toggle()' in view
assert 'page.strokes.reversed().first(where:' not in view

# Avoid inferring one huge selection transform map (shape drag, scale, snap,
# Pencil feedback) and the optional-binding fragment-join chain as expressions.
assert 'private func movedShapeHandle(_ original: InkStroke' in view
assert 'private func joinFragmentsIfPossible(_ target:' in view
assert 'let updated: [InkStroke] = transformBefore.map(updatedStroke)' in view
assert 'page.strokes = transformBefore.map {' not in view
assert 'let joined: [StrokeSample] = leading + Array(trailing.dropFirst())' in view
assert 'clippedHandleIndices = Array(joined.indices)' in view
assert 'let locked: CGPoint? = latchedSnap(to: point, radius: 20)' in view
assert 'let latched: CGPoint? = latchedSnap(to: point, radius: 21)' in view

# Keep the same grip acceptance tests and ordering without an unbounded
# boolean/map/contains chain. The actual geometry is checked by older tests.
assert 'let gripArea: CGRect = candidate.insetBy(dx: -16, dy: -16)' in view
assert 'return !handles.contains { gripArea.contains($0) }' in view
print('OK: V33 NotebookView isolated expressions and selection/tape contracts')
