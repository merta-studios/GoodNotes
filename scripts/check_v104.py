#!/usr/bin/env python3
"""Contract & structural checks for GoodNotesBetaV104 (all 16 requested features & fixes)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "GoodNotesBetaV104.swiftpm"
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
            if not stack or pairs[stack[-1][0]] != ch:
                print(f"FAIL: Unbalanced '{ch}' in {path.name}:{line}", file=sys.stderr)
                sys.exit(1)
            stack.pop()
            if interp_depth_stack and len(stack) == interp_depth_stack[-1]:
                interp_depth_stack.pop()
                in_string = True
        i += 1

    if stack:
        opener, oline = stack[-1]
        print(f"FAIL: Unclosed '{opener}' in {path.name}:{oline}", file=sys.stderr)
        sys.exit(1)


def main() -> None:
    # Structural syntax balance check across ALL Swift files in V104
    swift_files = sorted(SRC.glob("*.swift"))
    require(len(swift_files) >= 50, f"Expected >=50 Swift source files, found {len(swift_files)}")
    for sf in swift_files:
        check_balanced_delimiters(sf)

    nv = read("NotebookView.swift")
    brush = read("BrushNib.swift")
    prefs = read("PenPreferences.swift")
    pen_set = read("PenSettingsViewController.swift")
    pk = read("PencilKitProjectionView.swift")
    text_dock = read("TextDockView.swift")
    dock = read("DockDragRecognizer.swift")
    eraser = read("EraserControls.swift")
    sel = read("SelectionControls.swift")
    convert = read("HandwritingConvertOverlayView.swift")
    multi = read("MultiPageDocument.swift")
    squeeze = read("SqueezeRadialBar.swift")
    zoom = read("ZoomViewFeature.swift")

    # #1: Brush speed-width toggle + 10-step effect slider (0-100%, default 50%, 10x geometric curve)
    require("var speedEffect = 50" in prefs, "#1: speedEffect default 50 missing in PenPreferences")
    require("speedEffect: Int = 50" in brush, "#1: BrushNib.strokeWidths speedEffect param missing")
    require("pow(10.0, activeEffect)" in brush, "#1: 10x geometric speed divisor missing in BrushNib")
    require("Stärke nach Geschwindigkeit anpassen" in pen_set, "#1: Brush speed toggle label missing")
    require("Stärke des Effekts" in pen_set, "#1: Brush effect slider label missing")
    require("speedEffect: appearance.speedEffect" in pk, "#1: PencilKitProjectionView Brush speedEffect pass-through missing")
    require(nv.count("speedEffect: appearance.speedEffect") >= 2, "#1: NotebookView BrushNib speedEffect pass-through missing")
    require("speedEffect: subtype.speedEffect" in nv, "#1: NotebookView currentAppearance speedEffect missing")

    # #2: Sticky Bar 3 never hides on active Bar 2 tap
    require("if hidden && compactStickyActive { return }" in nv, "#2: setFloatingHidden must never hide Sticky Bar 3")

    # #3: No accidental haptics during Bar 2 / Bar 3 scrolling
    require("private var isAnyToolbarScrolling: Bool" in nv, "#3: isAnyToolbarScrolling guard missing")
    require("guard !isAnyToolbarScrolling else { return }" in nv, "#3: feedback scroll guard missing")
    require("bar2ScrollView.delegate = self" in nv, "#3: bar2ScrollView scroll tracking missing")

    # #4: Sticky Bar 3 Pen & Text layout fixes + Pen sub-tool scroll retention
    require("if !penToPen {" in nv and "compactStickyScroll.setContentOffset(.zero" in nv,
            "#4: Sticky Bar 3 must not reset scroll offset on Pen sub-tool switch")
    require("let width: CGFloat = (side || compactStickyActive)" in nv,
            "#4: Pen Bar 3 must stay unclamped in compactStickyActive")
    require("let colorToFontGap: CGFloat = 8" in text_dock, "#4: TextDockView color-to-font spacing missing")
    require("let iconW: CGFloat = btnSide" in text_dock, "#4: TextDockView square icon buttons missing")
    require("let fontW: CGFloat = 128" in text_dock and "let sizeW: CGFloat = 74" in text_dock,
            "#4: TextDockView full-width Font Family & Font Size missing")

    # #5: Earlier Sticky Bar 3 switch threshold for Pen & Text
    require("if preparedTool == .text {\n            requiredWidth = TextDockView.horizontalPreferredWidth" in nv,
            "#5: Dynamic Text Sticky Bar 3 threshold missing")

    # #6: Strict mutual exclusion between side-docked Bar 3 scroll vs horizontal undock
    require("var onDidBeginDrag: (() -> Void)?" in dock, "#6: DockDragRecognizer.onDidBeginDrag missing")
    require("dockHold.scrollAxisForStart =" in nv, "#6: dockHold.scrollAxisForStart wiring missing")
    require("dockHold.onDidBeginDrag =" in nv, "#6: dockHold.onDidBeginDrag scroll cancellation wiring missing")

    # #7: Bottom Sheet live drag-down without layoutSubviews overwrite
    require("var isInteractivelyDraggingSheet: Bool" in eraser,
            "#7: AccessoryBubble.isInteractivelyDraggingSheet missing")
    for fn_guard in [
        "if preparedPanel.isInteractivelyDraggingSheet { return }",
        "if popover.isInteractivelyDraggingSheet { return }",
        "if penBubble.isInteractivelyDraggingSheet { return }",
        "if arrowheadSheetBubble.isInteractivelyDraggingSheet { return }",
        "if sidebarSheetBubble.isInteractivelyDraggingSheet { return }",
    ]:
        require(fn_guard in nv, f"#7: Missing live-drag guard: {fn_guard}")

    # #8 & #9: Bar 2 B01AddPageColor + white selection tiles for Add Page & More
    require('let addPageName = addPageOpen ? "B01AddPageColor" : "B01AddPageBlack"' in nv,
            "#8: B01AddPageColor active icon missing")
    require("private let addPageSelectedTile = UIView()" in nv, "#9: addPageSelectedTile missing")
    require("private let moreSelectedTile = UIView()" in nv, "#9: moreSelectedTile missing")

    # #10: All 12 B02 Convert icons installed and wired
    b02_assets = [
        "B02ConvertMenuGreen", "B02ConvertMenuBlack", "B02ConvertMenuWhite",
        "B02ConvertTextGreen", "B02ConvertTextBlack", "B02ConvertTextWhite",
        "B02ConvertMathGreen", "B02ConvertMathBlack", "B02ConvertMathWhite",
        "B02ConvertHandwritingGreen", "B02ConvertHandwritingBlack", "B02ConvertHandwritingWhite",
    ]
    for asset in b02_assets:
        require((ASSETS / f"{asset}.imageset").is_dir(), f"#10: Missing asset {asset}.imageset")
    require('.convertMenu: "B02ConvertMenuGreen"' in sel, "#10: SelectionGlyph B02ConvertMenuGreen missing")
    require('.convertToText: "B02ConvertTextGreen"' in sel, "#10: SelectionGlyph B02ConvertTextGreen missing")
    require('.convertToMath: "B02ConvertMathGreen"' in sel, "#10: SelectionGlyph B02ConvertMathGreen missing")
    require("B02ConvertTextWhite" in convert, "#10: Convert modal button B02ConvertTextWhite missing")

    # #11, #12, #13: AI dedup, Scribble-safe scroll, multi-line AI prompts
    require("deduplicatedVariants" in convert, "#11: AI suggestion deduplication missing")
    require("UIScribbleInteractionDelegate" in convert, "#12: UIScribbleInteractionDelegate missing")
    require("showAIGenerationFailed" in convert, "#13: Distinct AI generation failure vs unavailable missing")

    # #14: Multi-page fixes (mostVisiblePageIndex, prefetch=3, hi-res zoom, unified shadow, outside dismiss)
    require("func mostVisiblePageIndex(" in multi, "#14: DocumentPagesLayout.mostVisiblePageIndex missing")
    require("prefetch: Int = 3" in multi, "#14: visiblePageRange prefetch=3 default missing")
    require("func applyTheme(dark: Bool)" in multi, "#14: PassivePageSlotView.applyTheme missing")
    require("fingerScrollContent.layer.shadowOpacity = 0" in nv, "#14: fingerScrollContent stacking shadow not removed")
    require("prefetch: 3" in nv, "#14: NotebookView updateVisiblePassivePages prefetch=3 missing")
    require("let clearIdx = self.mostVisiblePageIndex()" in nv, "#14: confirmClearPage must target most visible page")
    require("self.canvasRect.contains(point)" in nv, "#14: OutsidePopoverTouch must accept margins & all pages")

    # #15: Global reliable popover dismissal
    require("private func dismissAllOpenPopovers(" in nv, "#15: dismissAllOpenPopovers helper missing")

    # #16: Complete Zoom View Mode
    require("struct ZoomViewState" in zoom, "#16: ZoomViewState missing")
    require("final class ZoomOverviewOverlayView" in zoom, "#16: ZoomOverviewOverlayView missing")
    require("final class ZoomViewPanelView" in zoom, "#16: ZoomViewPanelView missing")
    require("Wähle ein anderes Tool. Draw Shape ist hier nicht geeignet." in zoom,
            "#16: Draw Shape incompatibility message missing")
    require("case zoomView" in squeeze and "isZoomViewActive" in squeeze, "#16: SqueezeRadialBar zoomView tool missing")
    require("static func renderDocumentSlice(" in multi, "#16: PassivePageRenderer.renderDocumentSlice missing")
    require("private func setZoomViewActive(" in nv, "#16: NotebookView.setZoomViewActive missing")
    require("triggerZoomAutoAdvancePreviewIfNeeded" in nv, "#16: Auto-advance >50% blue preview trigger missing")
    require("panZoomAreaByScreenDelta" in nv, "#16: Zoom Area & Squeeze Move panning missing")
    require("case .zoomView:\n                self.toggleZoomView(animated: true)" in nv,
            "#16: SqueezeRadialBar onSelectTool .zoomView handler missing")

    print("OK: GoodNotesBetaV104 all 16 contracts + balanced Swift syntax across all files verified!")


if __name__ == "__main__":
    main()
