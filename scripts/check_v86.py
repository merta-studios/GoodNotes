#!/usr/bin/env python3
"""Static and mathematical checks for V86 (V85 fixes/features + compiler/warning cleanup)."""
import math
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
pkg = root / "GoodNotesBetaV86.swiftpm"
src = pkg / "Sources"

def read(rel: str) -> str:
    return (src / rel).read_text(encoding="utf-8")

nb = read("NotebookView.swift")
grain = read("PencilGrain.swift")
marker_nib = read("MarkerNib.swift")
pk = read("PencilKitProjectionView.swift")
pen_settings = read("PenSettingsViewController.swift")
eraser_ctrl = read("EraserControls.swift")
sel_ctrl = read("SelectionControls.swift")
sel_list = read("SelectionListViewController.swift")
sel_geo = read("SelectionGeometry.swift")
note_geo = read("StickyNoteGeometry.swift")
stroke = read("Stroke.swift")
screenshot = read("SelectionScreenshotViewController.swift")
img_store = read("ImageAssetStore.swift")
img_grid = read("ImagePickerGridView.swift")
img_crop = read("ImageCropOverlayView.swift")
info_plist = (pkg / "Info.plist").read_text(encoding="utf-8")

# 1. Buntstift: premultiplied RGBA mask (valid non-optional CGColorSpace), steeper pressure curve, wave preview.
assert "CGImageAlphaInfo.premultipliedLast.rawValue" in grain, "PencilGrain must use premultiplied RGBA mask"
assert "space: nil" not in grain, "CGContext space must be non-optional CGColorSpace"
assert "pow(Double(normalized), 2.35)" in grain, "PencilGrain must use steeper pressure curve"
assert "0.045 + 0.915 * strength" in pk, "PK pencil ink must start weaker at light pressure"
assert "steps = 150" in pen_settings, "PenWavePreview pencil must draw dense grain curve"

# 2. Popovers: only scroll when overflowing & never cancel slider drags.
assert "if view is UISlider || view is UISwitch { return false }" in eraser_ctrl
assert "private var scroll = BubbleScrollView()" in pen_settings
assert "let replacement = BubbleScrollView()" in pen_settings
assert "scroll.isScrollEnabled = needsScroll" in pen_settings
assert "scroll.isScrollEnabled = needsScroll" in sel_list
assert "contentView.isScrollEnabled = needsVerticalScroll" in eraser_ctrl

# 3. No double haptics during snapping / shape recognition.
assert "private func emitCanvasSnapFeedback(" in nb
assert "lastCanvasSnapFeedbackTime" in nb
assert "self.emitCanvasSnapFeedback(at: location, pathCompleted: true" in nb

# 4. Lasso beyond paper edges (not clipped to pageFrame).
assert "selectionOverlay.clipRect = CGRect(x: 0, y: clipTop," in nb
assert "pageFrame.intersection(CGRect(x: 0, y: clipTop" not in nb

# 5. Resize/stretch shapes without exploding circles/ovals into dense vertices.
assert "private static func transformedEllipse(" in sel_geo
assert "let keepShape = original.shape != nil" in nb
# Mathematical sanity check of 2x2 affine ellipse eigendecomposition under non-uniform stretch (sx=2, sy=0.5):
rx, ry, theta = 0.2, 0.2, 0.4
c, s = math.cos(theta), math.sin(theta)
e1x, e1y = 2.0 * rx * c, 0.5 * rx * s
e2x, e2y = -2.0 * ry * s, 0.5 * ry * c
m11 = e1x*e1x + e2x*e2x
m22 = e1y*e1y + e2y*e2y
m12 = e1x*e1y + e2x*e2y
disc = math.hypot(m11 - m22, 2*m12)
a = math.sqrt(0.5 * (m11 + m22 + disc))
b = math.sqrt(0.5 * (m11 + m22 - disc))
assert abs(a - 0.4) < 1e-9 and abs(b - 0.1) < 1e-9, f"Ellipse axes wrong: {a}, {b}"

# 6. Barrel rotation clockwise direction fixed.
assert "angle = signedBeyond" in nb

# 7. Edit Points interior grab requires fillOpacity >= 0.1.
assert "$0.appearance.fillOpacity >= 0.1 && SelectionGeometry.isClosedShape($0)" in nb

# 8. Visual bounding box & stroke-width hit testing (including upright rounded highlighter).
assert "static func sampleVisualHalfExtents(" in sel_geo
assert "static func hitsPaintedStroke(" in sel_geo
assert "hitsOrientedNib" in sel_geo

# 9. Tape reveal/hide buttons update in place without rebuild() slide animation.
assert "self.revealAllTapesButton?.isEnabled = false" in pen_settings
assert "self.hideAllTapesButton?.isEnabled = false" in pen_settings

# 10. EmptyRadialBar 25% closer (radius - 73.5) and rotated 5 deg counter-clockwise (- 5 * .pi / 180).
assert "min(bounds.width, bounds.height) / 2 - 73.5" in eraser_ctrl
assert "- 5 * .pi / 180" in eraser_ctrl

# 11. Tapping unfolded Sticky Note enters Resize mode directly.
assert nb.count("performSelectionAction(.resize, feedback: false)") >= 5

# 12. Folded corner ~70% of V84's 14pt -> 9.8pt.
assert "CGFloat(9.8)" in note_geo and ": 9.8) * frameWidth / 720" in note_geo

# 13. No tile invalidation when only Sticky Notes / Images change.
assert "Self.paperInkSubset(committedSourceStrokes) == Self.paperInkSubset(strokes)" in pk
assert "guard affectsPaperInk else {" in pk

# 14. Protruding geometric shapes owned by unfolded note clickable outside note.
assert "private func isVisibleForOutsideTap(" in nb

# 15. Minimum Sticky Note size enforced on BOTH corners and edge handles.
assert "if [0, 3, 6].contains(handle) { loU = hiU - minSize }" in nb
assert "if [0, 1, 4].contains(handle) { loV = hiV - minSize }" in nb

# 16. Edit Points allows detaching/transferring shapes out of Sticky Notes.
assert "editingNoteShapeInPoints" not in nb

# 17. Eraser visually unclipped around Sticky Notes while preserving scoping.
assert "previewOverlay.eraserNoteClip = screenRect" not in nb
assert "guard !original.isNote, !original.isImage, original.noteParent == eraserNoteID" in nb

# 18. Sticky Notes visible in full-page base layer when zoomed/panning.
assert "baseView.frame = pageBounds" in pk
assert "baseView.isHidden = false" in pk

# 19. Lasso "..." menu always includes ALL actions (incl. fold, unfold, cropImage) via fast O(N) appends.
assert 'MenuEntry(action: .fold, title: "Einklappen"' in nb
assert 'MenuEntry(action: .unfold, title: "Ausklappen"' in nb
assert 'MenuEntry(action: .cropImage, title: "Bild zuschneiden"' in nb
assert "penPanel is LassoColorPickerViewController" not in nb
assert "let initialInterval =" not in nb
assert "br = c[2]" not in img_store
assert "guard polygon.count >= 3, let first = polygon.first" not in marker_nib
assert "let radius = inkDiameter / 2" not in nb
assert "private func showSelectionScreenshot() {\n        guard !selectedIDs.isEmpty, pageFrame.width > 0 else { return }" in nb
assert "let dt: CFTimeInterval" in nb

# 20. Custom in-app ScreenshotOverlayView below hoverOverlay + semi-transparent chrome + pinch/zoom + save toast.
assert "final class ScreenshotOverlayView: UIView, UIScrollViewDelegate" in screenshot
assert "UIBlurEffect(style: .systemThinMaterial)" in screenshot
assert "scrollView.maximumZoomScale = 8" in screenshot
assert 'showNotice("✓  In Fotos gesichert")' in nb
assert "insertSubview(overlay, belowSubview: hoverOverlay)" in nb

# 21. Trash delete button sits immediately before "..." in Lasso SelectionActionBar.
assert ".fold, .unfold, .delete, .menu]" in sel_ctrl

# 22. Complete Images Tool & Crop system.
assert "NSPhotoLibraryUsageDescription" in info_plist
assert "static let columns: Int = 4" in img_grid
assert "static let maxRecentPhotos: Int = 51" in img_grid
assert "side * 4.5 + spacing * 4" in img_grid
assert "isAnimatedGIF" in img_grid
assert "PhotoLibraryTileCell" in img_grid
assert "final class ImageCropOverlayView: UIView" in img_crop
assert "final class ImageAssetStore" in img_store
assert "var isImage = false" in stroke
assert "extension NotebookView: PHPickerViewControllerDelegate" in nb
crop_png = pkg / "Resources/ToolIcons.xcassets/B06CropImage.imageset/g08-bild-zuschneiden-gruen.png"
assert crop_png.is_file() and crop_png.stat().st_size > 500, "Missing B06CropImage PNG asset"

print("OK: all V86 compiler-fix, geometry, UI, images, and crop checks passed")
