"""V67 rendering/UI source contracts; not an iPad/Pencil behavior test."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
version = (root / "VERSION").read_text().strip()
assert version == "67"
sources = root / f"GoodNotesBetaV{version}.swiftpm/Sources"
source = (sources / "NotebookView.swift").read_text()


def method_body(start_signature: str, end_signature: str) -> str:
    start = source.index(start_signature)
    end = source.index(end_signature, start + len(start_signature))
    return source[start:end]


# The More button keeps its toolbar artwork and generic activation feedback,
# but no longer presents or advertises the performance-diagnostics screen.
assert '["AddPage", "Share", "More"]' in source
assert '["Seite hinzufügen", "Teilen", "Weitere Optionen"]' in source
assert 'button.accessibilityLabel = labels[index] + " (noch ohne Funktion)"' in source
assert 'lowerBar.addSubview(button) // Visual feedback only; no command.' in source
assert 'openDiagnosticMode' not in source
assert 'PerformanceDiagnosticsViewController' not in source
assert 'diagnosticRecordingDot' not in source
assert 'startDiagnosticCapture' not in source
assert 'if view === self.bar2Right[2]' not in source
assert 'button === bar2Right[2]' not in source
assert not (sources / "PerformanceDiagnosticsViewController.swift").exists()

# During contact and after lift, the canvas uses the same Core Graphics
# renderer and width/nib geometry. Committed strokes enter the retained tiles
# through renderInk rather than being converted to PencilKit geometry.
canvas_draw = method_body(
    "override func draw(_ rect: CGRect)",
    "private var inkReferenceFrame:",
)
assert "drawCachedInk(in: ctx, frame: frame, dirty: rect)" in canvas_draw
assert "One renderer owns both the live tail and committed ink" in canvas_draw
assert "PencilKit" not in source
assert not (sources / "PencilKitProjectionView.swift").exists()
assert "insertSubview(pencilKitProjection" not in source
assert "insertSubview(selectionOverlay, at: 0)" in source
cached_draw = method_body("private func drawCachedInk(", "private func drawSelectionTransform(")
assert "let writing = activePencil != nil && tool != .lasso" in cached_draw
assert "renderInk(current, in: ctx, frame: frame, preview: false," in cached_draw
assert "stage: .liveCanvas" in cached_draw
append_tile = method_body(
    "private func appendStrokeToInkTiles(", "private func commitStrokeToCache(")
assert "renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false," in append_tile
assert "cachedBase: true, stage: .regionalRepair" in append_tile
commit = method_body("private func commitStrokeToCache(", "private func orderedLayerStrokes(")
assert "appendStrokeToInkTiles(stroke, dirty: dirty," in commit
assert "rebakeInkRegion(dirty, previousStrokeCount: inkLayerCount)" in commit
assert "let width = max(minimumWidth, CGFloat(mm / 148) * frame.width)" in source
assert "private let spatialReferenceWidth: CGFloat = 720" in source

# Slightly improve magnified raster quality without increasing zoom-time
# allocations without bound: stay at the existing total cache budget and use
# only an 8% oversampling margin, under a 3,072px raster cap.
assert "private let inkTileSize: CGFloat = 256" in source
assert "private let inkTileRasterLimit: CGFloat = 3072" in source
assert "private let inkTileSupersampling: CGFloat = 1.08" in source
assert "private let inkTileBleed: CGFloat = 4" in source
assert "private let inkTileMemoryLimit = 96 * 1024 * 1024" in source
scale = method_body("private func inkTileScale(", "private func makeInkTile(")
assert "displayScale * frame.width / spatialReferenceWidth" in scale
assert "inkTileSupersampling" in scale
assert "inkTileRasterLimit / (inkTileSize + 2 * inkTileBleed)" in scale

# Keep the other existing More-row controls and the local diagnostics data
# model; this change removes only the diagnostics entry point/UI.
assert (sources / "PerformanceDiagnostics.swift").is_file()
assert (sources / "RenderQualitySettings.swift").is_file()

print("OK: V67 same-renderer lift handoff, bounded tile quality, and diagnostics detached from More")
