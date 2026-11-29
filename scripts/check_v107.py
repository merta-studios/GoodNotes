#!/usr/bin/env python3
"""Contract & structural checks for GoodNotesBetaV107 (all 11 requested features & fixes)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "GoodNotesBetaV107.swiftpm"
SRC = PKG / "Sources"


def read(name: str) -> str:
    return (SRC / name).read_text(encoding="utf-8")


def require(condition: bool, message: str) -> None:
    if not condition:
        print(f"FAIL: {message}", file=sys.stderr)
        sys.exit(1)


def check_balanced_delimiters(path: Path) -> None:
    """Verify balanced {}, (), [] across Swift code (ignoring strings & comments)."""
    text = path.read_text(encoding="utf-8")
    stack: list[tuple[str, int]] = []
    pairs = {"{": "}", "(": ")", "[": "]"}
    closing = set(pairs.values())
    i = 0
    n = len(text)
    line = 1
    in_line_comment = False
    block_comment_depth = 0
    in_string = False
    in_multiline_string = False
    interp_depth_stack: list[int] = []

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if ch == "\n":
            line += 1
            in_line_comment = False
            i += 1
            continue
        if in_line_comment:
            i += 1
            continue
        if block_comment_depth > 0:
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_comment_depth -= 1
                i += 2
            else:
                i += 1
            continue
        if in_multiline_string:
            if text[i:i + 3] == '"""':
                in_multiline_string = False
                i += 3
            elif ch == "\\":
                i += 2
            else:
                i += 1
            continue
        if in_string:
            if ch == "\\":
                if nxt == "(":
                    in_string = False
                    interp_depth_stack.append(len(stack))
                    stack.append(("(", line))
                    i += 2
                else:
                    i += 2
            elif ch == '"':
                in_string = False
                i += 1
            else:
                i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            block_comment_depth = 1
            i += 2
            continue
        if text[i:i + 3] == '"""':
            in_multiline_string = True
            i += 3
            continue
        if ch == '"':
            in_string = True
            i += 1
            continue

        if ch in pairs:
            stack.append((ch, line))
        elif ch in closing:
            require(bool(stack), f"{path.name}:{line}: unexpected '{ch}'")
            opener, open_line = stack.pop()
            require(
                pairs[opener] == ch,
                f"{path.name}:{line}: '{ch}' does not match '{opener}' opened on line {open_line}",
            )
            if ch == ")" and interp_depth_stack and len(stack) == interp_depth_stack[-1]:
                interp_depth_stack.pop()
                in_string = True
        i += 1

    require(not stack, f"{path.name}: unclosed delimiter(s) remaining: {stack[-5:]}")


def main() -> None:
    require((ROOT / "VERSION").read_text(encoding="utf-8").strip() == "107",
            "VERSION file must be 107")
    require(PKG.is_dir(), "GoodNotesBetaV107.swiftpm directory must exist")
    require((SRC / "GoodNotesBetaV107App.swift").is_file(), "GoodNotesBetaV107App.swift must exist")
    require((SRC / "MoreTemplatesOverlayView.swift").is_file(), "MoreTemplatesOverlayView.swift must exist")

    swift_files = sorted(SRC.glob("*.swift"))
    require(len(swift_files) >= 30, f"Expected >=30 Swift source files, found {len(swift_files)}")
    for sf in swift_files:
        check_balanced_delimiters(sf)

    nb = read("NotebookView.swift")
    pk = read("PencilKitProjectionView.swift")
    mp = read("MultiPageDocument.swift")
    zm = read("ZoomViewFeature.swift")
    sc = read("SelectionControls.swift")
    ec = read("EraserControls.swift")
    pt = read("PageTemplatesFeature.swift")
    mt = read("MoreTemplatesOverlayView.swift")

    # #1 Zero-lag live Undo/Redo/Scrub
    require("keepExistingTilesUntilBaked: Bool = false" in pk,
            "#1: PencilKitProjectionView.setCommitted must support keepExistingTilesUntilBaked")
    require("scrubPreviewOverlayView" in nb,
            "#1: NotebookView must render off-main-thread scrub preview in scrubPreviewOverlayView")
    require("keepExistingTilesUntilBaked: true" in nb,
            "#1: NotebookView must perform atomic swap with keepExistingTilesUntilBaked: true")

    # #2 Read-Only Pencil + animated historyBar + zero top-bar jitter
    require("fingerScrollView.panGestureRecognizer.allowedTouchTypes" in nb,
            "#2: Read-Only mode must allow Pencil scrolling on fingerScrollView")
    require("fingerTapRecognizer?.allowedTouchTypes" in nb,
            "#2: Read-Only + hidden top bars must allow Pencil tap")
    require("syncFingerScrollViewGeometry" in nb,
            "#2: syncFingerScrollViewGeometry must guard against top-bar jitter")

    # #3 Zero-flash page switching & Z-index 0 page shadows
    require("final class PageShadowBackdropView" in mp,
            "#3: MultiPageDocument must define PageShadowBackdropView for Z-index 0 shadows")
    require("static func clear(from" in mp,
            "#3: MultiPageShadowStyle.clear(from:) must strip shadows from page views")
    require("pageShadowsContainer" in nb,
            "#3: NotebookView must host all page shadows on Z-index 0 in pageShadowsContainer")
    require("activePageBridgeView" in nb,
            "#3: NotebookView must bridge page switches with activePageBridgeView")

    # #4 Native Retina Zoom Area + strict hover isolation + non-jumping Blue Box
    require("let zoomCanvasStage" in zm and "let zoomPageTemplateView" in zm and "let zoomProjectionView" in zm,
            "#4: ZoomLoupeView must own native zoomCanvasStage, zoomPageTemplateView, zoomProjectionView")
    require("func updateBluePreviewImageIfVisible(" in zm,
            "#4: ZoomLoupeView must support async Retina Blue Box preview image update")
    require("zoomHandoffStrokes" in nb and "zoomLineRightmostDocX" in nb,
            "#4: NotebookView must manage zoomHandoffStrokes & monotonic zoomLineRightmostDocX")
    require("setZoomViewActive(false)" in nb or "func setZoomViewActive(" in nb,
            "#4: NotebookView must cleanly reset Zoom View state on deactivation")

    # #5 Smooth horizontal-only Sidebar glide
    require("clipsToBounds = false" in nb,
            "#5: Sidebar transition must keep clipsToBounds = false for smooth horizontal glide")

    # #6 Pill-locked Unlock button
    require("var usesCapsuleCorners" in ec,
            "#6: AccessoryButton must expose usesCapsuleCorners")
    require("usesCapsuleCorners = true" in sc,
            "#6: unlockWideButton in SelectionControls must lock capsule corners")

    # #7 Mixed-width horizontal clamping on Canvas & Zoom
    require("func visibleHorizontalSpan(" in mp,
            "#7: DocumentPagesLayout must expose visibleHorizontalSpan(minY:maxY:)")
    require("visibleHorizontalSpan(" in nb,
            "#7: NotebookView must use visibleHorizontalSpan for Canvas & Zoom horizontal bounds")

    # #8 Lowered bottom Bar 3 dock
    require("case .bottom:" in nb, "#8: Bottom dock handling must exist in NotebookView")

    # #9 Pinch zoom center/inset stability
    require("scrollViewWillBeginZooming" in nb and "scrollViewDidEndZooming" in nb,
            "#9: Pinch zoom lifecycle guards must be present in NotebookView")

    # #10 Add Page popover redesign & max-1 import
    require("preferredContentSize = CGSize(width: 384, height: 568)" in pt,
            "#10: AddPagePopoverViewController must be enlarged to 384x568")
    require("highlighted: false" in pt,
            "#10: AddPagePopoverViewController must not draw a green border on current page card")
    require("config.selectionLimit = 1" in nb and "allowsMultipleSelection = false" in nb,
            "#10: Add Page imports must strictly enforce max 1 item")

    # #11 Faithfully redesigned More Templates modal & Import Preview screen
    require("enum PaperHexColor" in pt and "private enum PaperHexColor" not in pt,
            "#11: PaperHexColor must be internal for MoreTemplatesOverlayView.swift")
    require("func moveCategory(from" in pt and "var isAtDefaultState: Bool" in pt
            and "func deleteSelected(" in pt,
            "#11: PageTemplateStore must expose moveCategory, isAtDefaultState, deleteSelected")
    require("final class SelectionCircleBadge" in mt and "final class DashedImportCardButton" in mt,
            "#11: MoreTemplatesOverlayView.swift must define SelectionCircleBadge & DashedImportCardButton")
    require("enum ArrowDirection" in ec and "func applyTintedGlass(" in ec,
            "#11: EraserControls must support ArrowDirection (.down) & GlassCloseButton.applyTintedGlass")
    require("heroGraySection" in mt and "templatesLightSection" in mt and "importScrollView" in mt,
            "#11: MoreTemplatesOverlayView must implement gray hero, light templates, and import screen")
    require("beginImportPreview(" in mt and "beginImportPreview(" in nb,
            "#11: NotebookView must route custom template imports into MoreTemplatesOverlayView.beginImportPreview")
    require("Papier Einstellungen:" in mt and "Kategorien und Vorlagen zurücksetzen" in mt
            and "Vorlage importieren" in mt,
            "#11: Required German UI labels must be present in MoreTemplatesOverlayView")

    print(f"OK: GoodNotesBetaV107 passed all structural & V107 #1-#11 checks ({len(swift_files)} Swift files).")


if __name__ == "__main__":
    main()
