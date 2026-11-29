#!/usr/bin/env python3
"""Contract & structural checks for GoodNotesBetaV108 (all 12 requested features & fixes)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "GoodNotesBetaV108.swiftpm"
SRC = PKG / "Sources"
ASSETS = PKG / "Resources" / "ToolIcons.xcassets"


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
            require(bool(stack), f"{path.name}:{line}: unmatched '{ch}'")
            opener, open_line = stack.pop()
            require(pairs[opener] == ch,
                    f"{path.name}:{line}: '{ch}' does not match '{opener}' from line {open_line}")
            if ch == ")" and interp_depth_stack and len(stack) == interp_depth_stack[-1]:
                interp_depth_stack.pop()
                in_string = True
        i += 1

    require(not in_string and not in_multiline_string, f"{path.name}: unterminated string literal")
    require(block_comment_depth == 0, f"{path.name}: unterminated block comment")
    require(not stack, f"{path.name}: unclosed delimiters {stack[-3:]}")


def main() -> None:
    require((ROOT / "VERSION").read_text(encoding="utf-8").strip() == "108",
            "VERSION file must be 108")
    require(PKG.is_dir(), "GoodNotesBetaV108.swiftpm directory must exist")
    require((SRC / "GoodNotesBetaV108App.swift").is_file(),
            "GoodNotesBetaV108App.swift must exist")

    for asset in (
        "G13RotatePageGreen.imageset",
        "G13RotateRightGreen.imageset",
        "G13RotateLeftGreen.imageset",
        "G13Rotate180Green.imageset",
        "G15SettingsGreen.imageset",
        "B01Delete.imageset",
    ):
        require((ASSETS / asset / "Contents.json").is_file(),
                f"Required icon asset {asset} missing in ToolIcons.xcassets")

    swift_files = sorted(SRC.glob("*.swift"))
    require(len(swift_files) >= 35, f"Expected >= 35 Swift sources, found {len(swift_files)}")
    for path in swift_files:
        check_balanced_delimiters(path)

    nb = read("NotebookView.swift")
    pk = read("PencilKitProjectionView.swift")
    mp = read("MultiPageDocument.swift")
    pt = read("PageTemplatesFeature.swift")
    mt = read("MoreTemplatesOverlayView.swift")
    tp = read("TextPopoversViewController.swift")
    ps = read("PagesSidebarView.swift")
    pens = read("PenSettingsViewController.swift")

    # #1: Crisp viewport-cropped scrub preview
    require("static func renderCrop(" in mp,
            "#1: PassivePageRenderer.renderCrop must exist")
    require("PassivePageRenderer.renderCrop(" in nb,
            "#1: scheduleDebouncedScrubPreview must render viewport crop")
    require("if scrubPreviewOverlayView.isHidden {" in nb,
            "#1: scrubPreviewOverlayView.frame reset must be guarded while visible")

    # #2: Non-A5 aspect ratio fidelity (no hardcoded A5 referenceSize)
    require("activePageAspect" in pk and "instanceReferenceSize" in pk,
            "#2: PencilKitProjectionView must track dynamic activePageAspect / instanceReferenceSize")
    require("aspectKey" in pk,
            "#2: PencilKitProjectionView stroke cache must key on aspectKey")
    require("template.aspectRatio" in mp,
            "#2: PassivePageRenderer.render must use per-page template.aspectRatio")

    # #3 & #7: Crisp zero-fade tiled templates & Zoom View green box aspect
    require("CrispTemplateTiledLayer" in pt and "CATiledLayer" in pt,
            "#3/#7: PageTemplateBackgroundView must use zero-fade CrispTemplateTiledLayer")
    require("zoomAreaAspect" in nb,
            "#3: layoutZoomViewOverlays must rescale zoomRectDoc for zoomAreaAspect")

    # #4: Draw-&-Hold tip accuracy
    require("update.preciseLocation(in: self)" in nb,
            "#4: Draw-&-Hold touchesMoved must sample preciseLocation")

    # #5: 2-finger zoom stability
    require("scrollViewPinchActive" in nb,
            "#5: 2-finger fallback must be gated by scrollViewPinchActive")

    # #6: Smooth spring page-jump scroll animation
    require("isAnimatingPageJump" in nb,
            "#6: switchActivePage must protect spring scroll animation with isAnimatingPageJump")

    # #8: More Templates polish
    require("paperDropIndicatorView" in mt and "stepPaperDragAutoScroll" in mt,
            "#8: MoreTemplatesOverlayView must provide blue drop indicator & auto-scroll")
    require("Löschen (\\(count))" in mt,
            "#8: MoreTemplatesOverlayView must show red 'Löschen (N)' delete pill")
    require("handleKeyboardFrameChange" in mt,
            "#8: MoreTemplatesOverlayView must handle keyboard avoidance")

    # #9: Native PencilKit Crayon Buntstift
    require("PKInk(.crayon" in pk or "PKInkingTool.InkType.crayon" in pk or ".crayon" in pk,
            "#9: PencilKitProjectionView must use native PencilKit .crayon ink")
    require("liveCrayonCanvas" in pk and "setLiveCrayonStroke" in pk and "renderCrayonStroke" in pk,
            "#9: PencilKitProjectionView must expose liveCrayonCanvas, setLiveCrayonStroke, renderCrayonStroke")
    require("PencilKitProjectionView.renderCrayonStroke" in nb and "PencilKitProjectionView.renderCrayonStroke" in mp,
            "#9: NotebookView and MultiPageDocument must use renderCrayonStroke for Buntstift")
    require("import PencilKit" in pens and ".crayon" in pens,
            "#9: PenSettingsViewController must render Buntstift preview using PencilKit .crayon")

    # #10: Non-lasso popover height & keyboard reset
    require("keyboardDidHideNotification" in nb,
            "#10: NotebookView must observe keyboardDidHideNotification")

    # #11: Bar 2 "..." Rotate Page & Settings submenus + undoable page rotation
    require("enum PageRotationDirection" in tp,
            "#11: PageRotationDirection must be defined in TextPopoversViewController.swift")
    require("G13RotatePageGreen" in tp and "G13RotateRightGreen" in tp
            and "G13RotateLeftGreen" in tp and "G13Rotate180Green" in tp
            and "G15SettingsGreen" in tp,
            "#11: MorePopoverViewController must wire all G13* and G15SettingsGreen icons")
    require("func rotateActivePage(by direction: PageRotationDirection)" in nb,
            "#11: NotebookView must implement undoable rotateActivePage(by:)")
    require("beforeTemplate" in nb and "afterTemplate" in nb,
            "#11: HistoryEntry must preserve beforeTemplate/afterTemplate for undo/redo")

    # #12: Functional Pages Sidebar
    require("UICollectionViewDragDelegate" in ps and "UICollectionViewDropDelegate" in ps,
            "#12: PagesSidebarView must support drag-and-drop page reordering")
    require("B01Delete" in ps and "PassivePageRenderer.render(" in ps,
            "#12: PagesSidebarView must render async thumbnails and use B01Delete")
    require("func refreshPagesSidebar(" in nb and "func duplicatePage(at " in nb
            and "func deletePage(at " in nb and "func movePage(from " in nb,
            "#12: NotebookView must wire refreshPagesSidebar, duplicatePage, deletePage, movePage")

    print(f"OK: GoodNotesBetaV108 passed all structural & V108 #1-#12 checks ({len(swift_files)} Swift files).")


if __name__ == "__main__":
    main()
