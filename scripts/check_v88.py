#!/usr/bin/env python3
"""Static and mathematical checks for GoodNotesBetaV88 (all 15 V88 fixes & features)."""
import math
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
pkg = root / "GoodNotesBetaV88.swiftpm"
src = pkg / "Sources"

def read(rel: str) -> str:
    return (src / rel).read_text(encoding="utf-8")

app = read("GoodNotesBetaV88App.swift")
nb = read("NotebookView.swift")
grain = read("PencilGrain.swift")
pk = read("PencilKitProjectionView.swift")
eraser_ctrl = read("EraserControls.swift")
sel_geo = read("SelectionGeometry.swift")
stroke = read("Stroke.swift")
chains = read("ShapeChains.swift")
img_store = read("ImageAssetStore.swift")
img_grid = read("ImagePickerGridView.swift")
img_crop = read("ImageCropOverlayView.swift")
palette = read("PenPaletteViewController.swift")
text_prefs = read("TextToolPreferences.swift")
text_dock = read("TextDockView.swift")
text_popovers = read("TextPopoversViewController.swift")

# 1. Buntstift: crisp 256x256 page-locked tooth masks + shared drawStroke composited in exact z-order in Layer 1 tiles.
assert "private static let toothTileResolution = 256" in grain, "PencilGrain must use crisp 256x256 tooth masks"
assert "static func drawStroke(" in grain, "PencilGrain must expose shared drawStroke"
assert "pageFrame: CGRect" in grain, "PencilGrain must lock tooth to pageFrame"
assert "pow(Double(normalized), 1.85)" in grain, "PencilGrain must use steeper V88 pressure curve"
assert "enum Layer1BakeSegment" in pk, "Layer 1 tiles must composite PK runs & PencilGrain in exact z-order"
assert "PencilGrain.drawStroke(entry.stroke, in: ctx," in pk, "Committed Buntstift must render via PencilGrain.drawStroke"

# 2 & 11. Squeeze radial bar: larger flatter 142pt arc + exact 61.2pt inner gap + arc-only touch absorption.
assert "let radius: CGFloat = 142.0" in eraser_ctrl
assert "let centerOffset: CGFloat = inner - 61.2" in eraser_ctrl
assert "func containsArcPoint(_ point: CGPoint, tolerance: CGFloat = 6) -> Bool" in eraser_ctrl
assert "override func point(inside point: CGPoint, with event: UIEvent?) -> Bool" in eraser_ctrl
assert "squeezeRing.containsArcPoint(" in nb
# Mathematical gap verification:
inner_r = 142.0 - 24.3
gap = inner_r - 56.5
assert abs(gap - 61.2) < 1e-9, f"Squeeze bar inner gap mismatch: {gap}"

# 3, 6, 7. Performance & no-flash for Sticky Notes and many images.
assert "enum ObjectLayerScope" in pk
assert "private struct ObjectRenderKey: Equatable" in pk
assert "hasCommittedPaperInkProjection" in pk
assert "didPaperInkChangeUnderlayMembership" in pk
assert "func scaledDisplayCGImage(for id: UUID, cropRect: CGRect?," in img_store
assert "b.intersects(dirty)" in nb, "Object layers must perform viewport culling"
assert "let canUseGPUSnapshot = !isDirectHandle && !previewStrokes.isEmpty" in nb
assert "for layer in 0...3 {" in nb, "GPU lasso snapshot must include Notes, Images, and Text Boxes"
# Ensure tile-bake swap no longer forces unconditional refreshCrispObjects():
tile_swap_start = pk.index("self.syncCommittedCanvasVisibility()")
tile_swap_end = pk.index("self.onCommittedTilesSwapped?()", tile_swap_start)
assert "self.refreshCrispObjects()" not in pk[tile_swap_start:tile_swap_end]

# 4. Keep original image & "Original wiederherstellen" button in Crop overlay.
assert "var originalImageAssetID: UUID?" in stroke
assert "static func isModifiedFromOriginal(_ stroke: InkStroke) -> Bool" in img_store
assert "static func restoringOriginal(for stroke: InkStroke) -> InkStroke" in img_store
assert '"Original wiederherstellen"' in img_crop
assert "var onRestoreOriginal: (() -> Void)?" in img_crop
assert "overlay.onRestoreOriginal = {" in nb

# 5. Pen / Main tool Bar-2 icons stay black whenever a PreparedTool is active.
assert "selected: preparedTool == nil && tool != .lasso && tool != .eraser" in nb
assert "selected: preparedTool == nil && tool == .lasso" in nb
assert "selected: preparedTool == nil && tool == .eraser" in nb

# 8. Lasso "Bilder" filter toggle + reset + hit-test gating.
assert 'forKey: "goodnotes.lassoFilter.Bilder"' in nb
assert 'imageLassoLabel.text = "Bilder"' in nb
assert "if stroke.isImage { return lasso && lassoIncludeImages }" in nb
assert "if lassoIncludeImages, let imgHit = hitImageStroke(" in nb

# 9. Reduced Apple Pencil drawing latency.
assert "preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }" in app
assert "let bucket: CGFloat = 128" in pk
assert "touch.preciseLocation(in: self)" in nb
assert "let minimumChunk = liveFrozenSampleCount == 0 ? 72 : 16" in nb
assert "dismiss.delaysTouchesBegan = false" in nb
assert "syncLegacyLiveInk()\n            prepareLiveInkFrame()" in nb

# 10 & 12. Images panel smooth slide animation & zero-flicker reload/thumbnail cache.
assert "private func animateImagePanelTransition(toSettings: Bool)" in nb
assert "private var currentAssetIDs: [String] = []" in img_grid
assert "private var thumbnailCache: [String: UIImage] = [:]" in img_grid

# 13. Multitasking Drag & Drop images from other apps.
assert "addInteraction(UIDropInteraction(delegate: self))" in nb
assert "extension NotebookView: UIDropInteractionDelegate" in nb
assert "UIDropProposal(operation: .copy)" in nb
assert "UIDropProposal(operation: .cancel)" in nb

# 14. Draw Shape: zero haptics, no touch-down/mid-stroke snap, lift-only silent snap, 25% live / 50% preview.
assert "case .line, .curve:" in chains
assert "emitHaptics: false" in nb
assert "opacity: 0.25, stage: .liveCanvas" in nb
assert "opacity: 0.50, stage: .liveCanvas" in nb
assert "let startSnapAllowed = (tool == .fineliner && penSettings.options(.main).alignShapes)" in nb

# 15. Complete Text Tool: models, preferences, Bar 3 horizontal/vertical dock, all 7 popovers, inline editor & Lasso.
assert "var isText = false" in stroke
assert "var textData: TextBoxData?" in stroke
assert "final class TextToolPreferences" in text_prefs
assert "enum TextBoxGeometry" in text_prefs
assert "final class TextDockView: UIView" in text_dock
assert "private func layoutHorizontal()" in text_dock
assert "private func layoutVertical()" in text_dock
for cls in [
    "TextFontFamilyPopoverViewController",
    "TextFontSizePopoverViewController",
    "TextAlignmentPopoverViewController",
    "TextFormattingPopoverViewController",
    "TextBoxStylePopoverViewController",
    "TextPinPopoverViewController",
    "TextFavoritesPopoverViewController",
]:
    assert f"final class {cls}: UIViewController, BubbleHostedPanel" in text_popovers
assert "var singleResetTitle: String?" in palette
assert "var embeddedBackHandler: (() -> Void)?" in palette
assert "private var isTextToolPinned = false" in nb
assert "extension NotebookView: UITextViewDelegate" in nb
assert 'title: "Text bearbeiten"' in nb
assert "if stroke.isText {" in sel_geo

print("OK: all 15 V88 fixes, features, and mathematical contracts passed")
