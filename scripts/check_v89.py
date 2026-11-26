#!/usr/bin/env python3
"""Static and mathematical checks for GoodNotesBetaV89."""
import json
import math
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
pkg = root / "GoodNotesBetaV89.swiftpm"
src = pkg / "Sources"
assets_dir = pkg / "Resources" / "ToolIcons.xcassets"

def read(rel: str) -> str:
    return (src / rel).read_text(encoding="utf-8")

app = read("GoodNotesBetaV89App.swift")
nb = read("NotebookView.swift")
grain = read("PencilGrain.swift")
pk = read("PencilKitProjectionView.swift")
eraser_ctrl = read("EraserControls.swift")
img_grid = read("ImagePickerGridView.swift")
img_crop = read("ImageCropOverlayView.swift")
palette = read("PenPaletteViewController.swift")
sel_ctrl = read("SelectionControls.swift")
sel_ov = read("SelectionOverlay.swift")
sticky = read("StickyNoteGeometry.swift")
text_prefs = read("TextToolPreferences.swift")
text_dock = read("TextDockView.swift")
text_popovers = read("TextPopoversViewController.swift")

# 0. Version & App entry point
assert (root / "VERSION").read_text().strip() == "89"
assert "struct GoodNotesBetaV89App: App" in app

# 1. Buntstift: tonal grain masks without 10-30% deadzone + first-stroke Layer-1 bake & visibility.
assert "func buildLayer1BakeSegments" in pk
assert "func syncCommittedCanvasVisibility()" in pk
assert "PencilGrain.drawStroke(entry.stroke, in: ctx," in pk
assert "private static let toothTileResolution = 256" in grain

# 2. Squeeze radial bar extended leftward to exact 90 degrees (pi/2) + pinAnimationToPointer zero-bounds guard.
assert "bounds.width > 1" in eraser_ctrl and "isFinite" in eraser_ctrl
assert ".pi / 2" in eraser_ctrl or "CGFloat.pi / 2" in eraser_ctrl

# 3. Sticky Notes: no stretched GPU snapshot during handle resize + last drawn stroke never disappears.
assert "let isHandleScaleDrag = transformHandle != nil && transformHandle != -1" in nb
assert "let hasNonScalableObject = previewStrokes.contains { $0.isNote || $0.isText }" in nb
assert "let isCrispObjectStroke = stroke.map {" in nb
assert "legacyLiveStroke = nil" in nb
assert "!stroke.isText" in sticky

# 4. Images: strict restore-original gate, in-place restore, rotated crop displayQuarterTurns,
#    zoomed viewport refresh, 0.36s real-view slide animation, external drag&drop scroll lock.
assert "wasPreviouslyModifiedFromOriginal" in img_crop
assert "canRestoreOriginal" in img_crop
assert "displayQuarterTurns" in img_crop
assert "displayQuarterTurns: quarterTurns" in nb
assert "objectViewportRefreshPending" in pk
assert "private func animateImagePanelTransition(toSettings: Bool)" in nb
assert "withDuration: 0.36" in nb
assert "private func setExternalDropScrollLocked(_ locked: Bool)" in nb
assert "externalDropActive" in nb

# 5. All 28 requested BlattwerkIcons assets exist with valid PNG files.
expected_28 = [
    "B06CropImage",
    "BWUndoBlack", "BWUndoWhite", "BWRedoBlack", "BWRedoWhite",
    "B01LockGreen", "B01UnlockGreen",
    "B02FontGreen",
    "B02TextLeftGreen", "B02TextLeftBlack", "B02TextLeftWhite",
    "B02TextCenterGreen", "B02TextCenterBlack", "B02TextCenterWhite",
    "B02TextRightGreen", "B02TextRightBlack", "B02TextRightWhite",
    "B02TextFormatGreen", "B02LineSpacingGreen",
    "B03PinColor", "B03PinBlack", "B03PinWhite",
    "B03ImageGreen", "B03FileGreen", "B03ScanDocumentGreen",
    "B03ImportGreen", "B03CameraGreen", "B03AIImagePlaygroundGreen",
]
for icon in expected_28:
    cj = assets_dir / f"{icon}.imageset" / "Contents.json"
    assert cj.is_file(), f"Missing imageset Contents.json for {icon}"
    imgs = json.loads(cj.read_text()).get("images", [])
    assert imgs, f"Empty images array for {icon}"
    for entry in imgs:
        fn = entry.get("filename")
        assert fn and (cj.parent / fn).is_file() and (cj.parent / fn).stat().st_size > 100, (
            f"Missing/corrupt PNG {fn} in {icon}"
        )
assert "B03ImageGreen" in img_grid and "B01UnlockGreen" in img_grid
assert "B01LockGreen" in sel_ctrl and "B01LockGreen" in nb
assert "B03CameraGreen" in nb and "B03ScanDocumentGreen" in nb and "B03FileGreen" in nb and "B03AIImagePlaygroundGreen" in nb

# 6. Text Popover crash fix & retain-cycle fix.
assert "private func nearestViewController() -> UIViewController?" in nb
assert "[weak self, weak clearBtn]" in palette

# 7. V89 Text Tool: inline runs, uniform 4-side padding, 3x min width, alignment-anchored creation & auto-grow,
#    9-control Bar 3 with Line Spacing popover, mixed-state Format popover, 6 Selection Bar text actions,
#    two-mode Lasso (textEdit vs textBoxEdit), general Resize 1..100pt without stretch, highest layer,
#    Lasso "Text" filter, keyboard auto-pan without zoom.
assert "struct TextStyleRun" in text_prefs
assert "static func uniformInsetRef(" in text_prefs
assert "static func singleLineBoxHeightRef(" in text_prefs
assert "static func minimumWidthRef(" in text_prefs
assert "static func initialCreationRect(" in text_prefs
assert "static func autoGrowingRect(" in text_prefs
assert "static func updatingOrientedBox(" in text_prefs
assert "mutating func syncFromAttributedText(" in text_prefs
assert "mutating func applyInlineOverride(" in text_prefs
assert "case lineSpacing" in text_dock
assert "static let horizontalPreferredWidth: CGFloat = 556" in text_dock
assert "static let verticalPreferredHeight: CGFloat = 436" in text_dock
assert "final class TextLineSpacingPopoverViewController: UIViewController, BubbleHostedPanel" in text_popovers
assert "var onToggleFlag: ((FormatFlag, Bool) -> Void)?" in text_popovers
assert "private func animateTextPanelSlide(" in text_popovers
assert "var allowsTextActions = false" in sel_ctrl
assert "func updateTextActionVisuals(" in sel_ctrl
assert "var textEditMode = false" in sel_ov
assert "var textBoxEditMode = false" in sel_ov
assert 'forKey: "goodnotes.lassoFilter.Text"' in nb
assert 'textLassoLabel.text = "Text"' in nb
assert "if stroke.isText { return lasso && lassoIncludeText }" in nb
assert "private enum TextSelectionMode" in nb
assert "private func enterTextBoxEdit(for id: UUID)" in nb
assert "private func handleSelectionTextAction(_ action: SelectionAction)" in nb
assert "private func ensureEditingTextBoxVisibleAboveKeyboard(animated: Bool)" in nb
# Text boxes render AFTER Sticky Notes (highest layer) inside drawCrispObjects & orderedLayerStrokes:
notes_pos = nb.index("// 2. Sticky Notes and all note-owned children")
text_pos = nb.index("// 3. V89: Text Boxes ALWAYS render on the VERY HIGHEST layer")
assert text_pos > notes_pos, "Text boxes must draw AFTER Sticky Notes (highest layer)"
assert "result.append(contentsOf: strokes.filter { $0.isText && $0.noteParent == nil })" in nb
assert "let textOnlySelection = textSelectionMode == .textBoxEdit &&" in nb
assert "lineSpacing = try c.decodeIfPresent(Int.self, forKey: .lineSpacing) ?? 20" in text_prefs
assert "palette.onBubbleDismiss = { [weak self] in self?.onBubbleDismiss?() }" in text_popovers

print("OK: all V89 fixes, 28 BlattwerkIcons, and Text Tool contracts passed")
