#!/usr/bin/env python3
"""Contract & structural checks for GoodNotesBetaV106 (all 18 requested features & fixes)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "GoodNotesBetaV106.swiftpm"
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
            require(bool(stack), f"{path.name}:{line}: unexpected '{ch}'")
            opener, open_line = stack.pop()
            require(pairs[opener] == ch,
                    f"{path.name}:{line}: '{ch}' does not match '{opener}' opened on line {open_line}")
            if ch == ")" and interp_depth_stack and len(stack) == interp_depth_stack[-1]:
                interp_depth_stack.pop()
                in_string = True
        i += 1

    require(not stack, f"{path.name}: unclosed delimiter(s) remaining: {stack[-5:]}")


def main() -> None:
    require((ROOT / "VERSION").read_text(encoding="utf-8").strip() == "106",
            "VERSION file must be 106")
    require(PKG.is_dir(), "GoodNotesBetaV106.swiftpm directory must exist")
    require((SRC / "GoodNotesBetaV106App.swift").is_file(), "GoodNotesBetaV106App.swift must exist")

    # Balanced delimiters across all Swift source files
    swift_files = sorted(SRC.glob("*.swift"))
    require(len(swift_files) >= 55, f"Expected >= 55 Swift files, found {len(swift_files)}")
    for sf in swift_files:
        check_balanced_delimiters(sf)

    # Required V106 assets in ToolIcons.xcassets
    for img_set, filename in [
        ("G07CloseBlack.imageset", "g07-schliessen-schwarz.png"),
        ("G07CloseWhite.imageset", "g07-schliessen-weiss.png"),
        ("B03ScanDocumentGreen.imageset", "b03-dokument-scannen-gruen.png"),
        ("B03CameraGreen.imageset", "b03-kamera-gruen.png"),
        ("B03FileGreen.imageset", "b03-datei-gruen.png"),
    ]:
        p = ASSETS / img_set / filename
        require(p.is_file() and p.stat().st_size > 100, f"Missing/empty asset {p}")
        require(p.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n", f"Invalid PNG header in {p}")

    fountain = read("FountainNib.swift")
    brush = read("BrushNib.swift")
    multi_page = read("MultiPageDocument.swift")
    sel_overlay = read("SelectionOverlay.swift")
    sel_controls = read("SelectionControls.swift")
    eraser_ctrl = read("EraserControls.swift")
    text_popovers = read("TextPopoversViewController.swift")
    zoom_feat = read("ZoomViewFeature.swift")
    pk_proj = read("PencilKitProjectionView.swift")
    templates = read("PageTemplatesFeature.swift")
    app_swift = read("GoodNotesBetaV106App.swift")
    notebook = read("NotebookView.swift")

    # #1: Fountain & Brush speed effect scales thresholds only (constant full thinning depth)
    require("let speedScale = pow(4.0, (effect - 0.5) * 2.0)" in fountain,
            "#1: FountainNib must scale speed thresholds geometrically")
    require("return 0.03 + curved * 0.95" in fountain,
            "#1: FountainNib must preserve constant full thinning depth")
    require("minAttenuation = 0.08" in brush and "let speedDivisor: CGFloat = pow(10.0, effect)" in brush,
            "#1: BrushNib must keep constant minAttenuation = 0.08 while scaling speed threshold")

    # #2: Bar 2 & Sticky Bar 3 haptics restored with strict scroll suppression
    require("bar2ScrollStartOffsetX" in notebook and "bar2ScrollMovedDuringDrag" in notebook,
            "#2: NotebookView must track bar2 drag movement to guard haptics/clicks")

    # #3: Live undo/redo/squeeze scrubbing stays sharp (stale tiles evicted)
    require("invalidateHighResolutionTiles()" in pk_proj and "tilesNeedRefreshAfterHiddenChange" in pk_proj,
            "#3: PencilKitProjectionView must evict stale tiles during undo/redo/scrub commits")
    require("preserveUnaffectedTiles: false" in notebook and "allowsHighResolutionRefresh: true" in notebook,
            "#3: NotebookView must force crisp hi-res ink refresh during undo/redo/squeeze scrubbing")

    # #4 & #12: Read-Only / Top-Bars-Hidden Pencil tap, historyBar hidden, statusBar hidden
    require(".ignoresSafeArea()" in app_swift and ".statusBarHidden(" in app_swift and "prefersStatusBarHidden: Bool { true }" in app_swift,
            "#12: App root must ignore safe area and hide status bar")
    require("let paperTop: CGFloat = isTopBarsHidden ? 0" in notebook,
            "#12: Paper must extend cleanly to y = 0 when top bars are hidden")
    require("isTopBarsHidden || isReadOnlyMode" in notebook,
            "#4/#12: historyBar must hide cleanly when top bars are hidden or in read-only mode")

    # #5: Multi-page flicker/shadow/gap fix
    require("enum MultiPageShadowStyle" in multi_page,
            "#5: Shared MultiPageShadowStyle must exist in MultiPageDocument.swift")
    require("activePageBridgeView" in notebook and "MultiPageShadowStyle.apply" in notebook,
            "#5: NotebookView must use activePageBridgeView and shared MultiPageShadowStyle")

    # #6: Zoom View 120 FPS baked pages, post-stroke blue preview, instant Enter, G07 icons, ZoomMore options
    require("G07CloseWhite" in zoom_feat and "setCommittedImageImmediate" in zoom_feat,
            "#6: ZoomViewFeature must use G07 close icons and instant Enter swap")
    require("returnLineHeightCM" in zoom_feat and "autoAdvanceEnabled" in zoom_feat,
            "#6: ZoomViewState must persist line height (cm) and auto-advance toggle")
    require("updateAutoAdvanceAfterStroke" in zoom_feat and "bakedZoomPageImage" in notebook,
            "#6: Zoom View must use baked page caching and post-stroke auto-advance")
    require("PencilSwitch" in zoom_feat,
            "#6: ZoomMorePopoverViewController must include custom PencilSwitch for Auto-Advance")

    # #7: Slid table divider dots safe viewport & prioritized hit target
    require("func screenPointInfo(for dot: TableDividerDot" in sel_overlay,
            "#7: SelectionOverlay must expose screenPointInfo with safe insets")
    require("effectiveTableVisibleViewport" in notebook,
            "#7: NotebookView must compute effectiveTableVisibleViewport below top bars")

    # #8: Repeat-tap closes Lasso & Laser popovers
    require("if tool == .lasso && openPopover == .lasso" in notebook or "openPopover == .laser" in notebook,
            "#8: Repeat-tapping Lasso/Laser must close open popovers")

    # #9: Squeeze Bar dismiss restores prepared tool cleanly
    require("restorePreparedTool: true" in notebook,
            "#9: Squeeze Bar dismissal must restore prepared tool")

    # #10: Capsule Unlock button pill
    require("if lockedOnlyMode { return 138 }" in sel_controls and "unlockWideButton" in sel_controls,
            "#10: Unlock button must have clean capsule styling and preferredWidth = 138")

    # #11: Idle hi-res focus sync after scroll/zoom
    require("scheduleIdleHighResFocusSync" in notebook,
            "#11: NotebookView must schedule idle high-res focus sync after scroll/zoom")

    # #13: Uniform PenPalette RoundedActionButton rows
    require("func setValueText(" in eraser_ctrl and "convenience init(title: String" in eraser_ctrl,
            "#13: RoundedActionButton must support PenPalette-style title/value/icon/chevron rows")
    require("RoundedActionButton" in text_popovers and "RoundedActionButton" in templates,
            "#13: MorePopover & PageTemplates popovers must use RoundedActionButton")

    # #14: Mixed page sizes scrolling & zoom bounds
    require("zoomDocWidthMM" in notebook and "activeZoomPageDocRect" in notebook,
            "#14: NotebookView must respect mixed page sizes in Zoom View & scroll bounds")

    # #15: Bottom-docked Bar 3 upright left-to-right
    require("case .bottom: return 0" in notebook,
            "#15: Bottom-docked Bar 3 must remain upright (dockAngle(.bottom) == 0)")

    # #16: Draw & Hold end-of-stroke misfire prevention
    require("allowShapeHold: Bool = true" in notebook and "allowShapeHold: false" in notebook,
            "#16: finishTouches must pass allowShapeHold: false and guard short strokes")

    # #17: Add Page popover polish + anchored PHPicker popover
    require("ButtonScrollView()" in templates and "UISegmentedControl(" in templates,
            "#17: AddPagePopover must use ButtonScrollView and native UISegmentedControl")
    require("B03ScanDocumentGreen" in templates and "B03CameraGreen" in templates and "B03FileGreen" in templates,
            "#17: AddPagePopover must use official B03 icons")
    require("picker.modalPresentationStyle = .popover" in notebook,
            "#17: Add Page photo picker must present as popover anchored to Add Page button")

    # #18: More Templates modal redesign (non-backdrop-dismissing, 3 categories, 15 patterns, custom size/color/edit/import/reset)
    require("backdropTappedBounce" in templates and "Papier Einstellungen:" in templates,
            "#18: MoreTemplatesOverlayView must block outside-tap dismiss and show Papier Einstellungen:")
    for pat in ["twoColumn", "threeColumn", "meetingNotes", "isometric", "storyboard"]:
        require(f"case {pat}" in templates, f"#18: Missing new template pattern '{pat}'")
    for cat in ["Grundlagen", "Lernen & Schreiben", "Fach & Kreativ"]:
        require(f'"{cat}"' in templates, f"#18: Missing default template category '{cat}'")
    require("UIColorPickerViewController" in templates and "resetCategoriesToDefault" in templates,
            "#18: MoreTemplatesOverlayView must support custom paper color & reset to defaults")

    print("OK: GoodNotesBetaV106 passed all 18 contract & structural checks!")


if __name__ == "__main__":
    main()
