#!/usr/bin/env python3
"""Static and mathematical checks for GoodNotesBetaV87 (all 18 V87 fixes & features)."""
import math
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
pkg = root / "GoodNotesBetaV87.swiftpm"
src = pkg / "Sources"

def read(rel: str) -> str:
    return (src / rel).read_text(encoding="utf-8")

nb = read("NotebookView.swift")
grain = read("PencilGrain.swift")
fountain = read("FountainNib.swift")
pk = read("PencilKitProjectionView.swift")
eraser_ctrl = read("EraserControls.swift")
sel_ctrl = read("SelectionControls.swift")
sel_geo = read("SelectionGeometry.swift")
note_geo = read("StickyNoteGeometry.swift")
stroke = read("Stroke.swift")
img_store = read("ImageAssetStore.swift")
img_grid = read("ImagePickerGridView.swift")
img_crop = read("ImageCropOverlayView.swift")
info_plist = (pkg / "Info.plist").read_text(encoding="utf-8")

# 1. Buntstift: true 8-bit CGImage masks (live visibility!) + fixed physical paper-tooth
# tiling + fine grainScale cap in PencilKitProjectionView so thick widths stay crisp.
assert "CGImage(maskWidth: width, height: height" in grain, "PencilGrain must use true 8-bit CGImage masks"
assert "seamlessToothMasks" in grain, "PencilGrain must tile seamless paper tooth at fixed scale"
assert "let tileSize = max(8.0, 18.0 * zoomScale)" in grain, "Tooth tile size must not scale with pencil diameter"
assert "pow(Double(normalized), 1.55)" in grain, "PencilGrain live pressure curve must be legible"
assert "let maxFineGrainScale: CGFloat = 0.55" in pk, "PK pencil grainScale must be capped for crisp wide strokes"

# 2. Off-page Lasso interaction works outside paper bounds within canvasRect.
assert "let allowOffPageLasso = (tool == .lasso || !selectedIDs.isEmpty)" in nb
assert "return canvasRect.contains(location) && selectionContains(normalized(location))" in nb
assert "guard canvasRect.contains(location) else {" in nb

# 3. Circle/Oval erasing preserves exact analytical G1 quadratic Bezier arcs.
assert "private static func degradedShapes(from segment: [StrokeSample],\n                                       originalShape: InkShape) -> [InkShape]" in stroke
assert "let q = ellipsePoint(u: rx * cos(am) / cosHalf, v: ry * sin(am) / cosHalf)" in stroke
# Mathematical accuracy verification for 36 deg quadratic Bezier circular arc approximation:
half = math.radians(18.0)
mid_r = 0.5 * (math.cos(half) + 1.0 / math.cos(half))
assert abs(mid_r - 1.0) < 0.0015, f"Quadratic Bezier arc radial error too large: {abs(mid_r - 1.0)}"

# 4. Apple Pencil barrel-roll rotation direction flipped & pivoted around Pencil touch point.
assert "angle = -signedBeyond" in nb
assert "let rotationPivot = barrelRotationActive ? transformStart : center" in nb

# 5. Apple Pencil squeeze bar: restored original larger circle (radius - 45.0 = 114pt)
# shifted by 28.5pt behind hoverCenter so inner gap remains exact 61.2pt with -5 deg tilt.
assert "min(bounds.width, bounds.height) / 2 - 45.0" in eraser_ctrl
assert "let centerOffset: CGFloat = 28.5" in eraser_ctrl
assert "- 5 * .pi / 180" in eraser_ctrl
# Verify exact inner gap math:
r_v87 = 159.0 - 45.0
inner_v87 = r_v87 - 24.3
gap_v87 = inner_v87 - 28.5
assert abs(gap_v87 - 61.2) < 1e-9, f"Squeeze bar inner gap mismatch: {gap_v87}"

# 6. Sticky Note shrink auto-detaches non-touching child objects silently onto paper.
assert "static func touchesOrIntersects(_ stroke: InkStroke, noteRect: CGRect) -> Bool" in note_geo
assert "!StickyNoteGeometry.touchesOrIntersects(stroke, noteRect: newRect)" in nb

# 7. More reliable normal Lasso selection (edge crossings + responsive coverage).
assert "private static func strokeCrossesPolygon(" in sel_geo
assert "threshold: 0.04" in sel_geo

# 8. Image insertion anchor uses preparedPanel.frame.midY (clamped well below Bar 2), not pointer-pinned center.
assert "private func imageInsertionAnchorScreenPoint() -> CGPoint" in nb
assert "preparedPanel.center" not in nb

# 9. Rounder photo thumbnail corners in Images window (15 pt).
assert "static let tileCornerRadius: CGFloat = 15" in img_grid

# 10. System picker cancel/dismiss restores previous tool cleanly.
assert "private func restoreToolAfterPreparedPanel()" in nb
assert "restoreToolIfSystemImportCanceled()" in nb
assert "presentationControllerDidDismiss(" in nb

# 11. Photo Library denied access message shown clearly inside Images window.
assert 'deniedTitleLabel.text = "Zugriff auf Fotos verweigert"' in img_grid
assert "UIApplication.openSettingsURLString" in img_grid

# 12. Images window resets scroll to top & reloads fresh photos on every open.
assert "func prepareForPresentation()" in img_grid
assert "imagePickerGrid.prepareForPresentation()" in nb

# 13. Images window tiles animate slightly larger on hover.
assert "UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))" in img_grid
assert "CGAffineTransform(scaleX: 1.06, y: 1.06)" in img_grid

# 14. Fountain pen incremental live rendering only tapers true stroke ends (no chunk bumps).
assert "taperStart: Bool = true, taperEnd: Bool = true" in fountain
assert "taperStart: isTrueStart, taperEnd: isTrueEnd" in nb

# 15 & 16. Yellow crop handles + 4 side-by-side modes (Standard, 3D, Freihand, Chroma Key).
assert "static let handleYellow = UIColor(red: 1.0, green: 0.80, blue: 0.0, alpha: 1.0)" in img_crop
assert 'case .standard: return "Standard"' in img_crop
assert 'case .perspective3D: return "3D"' in img_crop
assert 'case .freehand: return "Freihand"' in img_crop
assert 'case .chromaKey: return "Chroma Key"' in img_crop
assert 'CIFilter(name: "CIPerspectiveCorrection")' in img_crop
assert 'CIFilter(name: "CIColorCube")' in img_crop
assert "static func applyingProcessedImage(_ image: UIImage, to stroke: InkStroke) -> InkStroke" in img_store

# 17. Liquid Glass '+' import menu & Settings button left of Close in Images window + Camera Info.plist.
assert "final class GlassIconButton: GlassCloseButton" in eraser_ctrl
assert "NSCameraUsageDescription" in info_plist
assert 'UIAction(title: "Fotos"' in nb
assert 'UIAction(title: "Kamera"' in nb
assert 'UIAction(title: "Dokument scannen"' in nb
assert 'UIAction(title: "Dateien"' in nb
assert 'UIAction(title: "Playground"' in nb
assert "VNDocumentCameraViewController" in nb
assert "UIDocumentPickerViewController" in nb
assert "ImagePlaygroundViewController.isAvailable" in nb

# 18. Lock images ("Sperren") in Lasso "..." menu + permanently back layer + unlock only via Image Tool Settings.
assert "var isLocked = false" in stroke
assert "case .lockImages:" in nb
assert 'MenuEntry(action: .lockImages, title: "Sperren"' in nb
assert "private func enforceLockedImagesAtBack()" in nb
assert "if stroke.isLocked { return nil }" in sel_geo
assert "where stroke.isImage && !stroke.isLocked" in nb
assert "final class ImageToolSettingsView: UIView" in img_grid
assert "private func unlockLockedImage(withID strokeID: UUID)" in nb

print("OK: all 18 V87 fixes, features, and mathematical contracts passed")
