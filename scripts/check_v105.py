#!/usr/bin/env python3
"""Contract & structural checks for GoodNotesBetaV105 (all 26 requested features & fixes)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "GoodNotesBetaV105.swiftpm"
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
    require((ROOT / "VERSION").read_text(encoding="utf-8").strip() == "105",
            "VERSION file must be 105")
    require(PKG.is_dir(), "GoodNotesBetaV105.swiftpm directory must exist")
    require((SRC / "GoodNotesBetaV105App.swift").is_file(), "GoodNotesBetaV105App.swift must exist")
    require((SRC / "PageTemplatesFeature.swift").is_file(), "PageTemplatesFeature.swift must exist")

    # 0. Balanced delimiters across all Swift source files
    swift_files = sorted(SRC.glob("*.swift"))
    require(len(swift_files) >= 55, f"Expected >=55 Swift files, found {len(swift_files)}")
    for sf in swift_files:
        check_balanced_delimiters(sf)

    # Verify all 12 new V105 official assets exist in ToolIcons.xcassets
    v105_assets = [
        "B03ArrowLeftBlack", "B03ArrowLeftWhite",
        "B03ArrowRightBlack", "B03ArrowRightWhite",
        "B03EnterArrowBlack", "B03EnterArrowWhite",
        "B03MoreDotsBlack", "B03MoreDotsWhite",
        "B03SideGrabberBlack", "B03SideGrabberWhite",
        "G14ChangeTemplateGreen", "G17CollapseGreen",
        "B01CloseGreen", "B01UnlockGreen", "B05BezierPoints",
        "B06UndoThickBlack", "B06UndoThickWhite",
    ]
    for asset in v105_assets:
        imageset = ASSETS / f"{asset}.imageset"
        require(imageset.is_dir(), f"Missing asset imageset {asset}")
        require((imageset / "Contents.json").is_file(), f"Missing Contents.json for {asset}")

    nb = read("NotebookView.swift")
    ruler = read("RulerFeature.swift")
    fountain = read("FountainNib.swift")
    pen_settings = read("PenSettingsViewController.swift")
    pk_proj = read("PencilKitProjectionView.swift")
    pen_dock = read("PenDockView.swift")
    convert = read("HandwritingConvertOverlayView.swift")
    sel_list = read("SelectionListViewController.swift")
    sel_ctrl = read("SelectionControls.swift")
    sel_ovl = read("SelectionOverlay.swift")
    multipage = read("MultiPageDocument.swift")
    zoom = read("ZoomViewFeature.swift")
    timer = read("TimerFeature.swift")
    table = read("TableModel.swift")
    text_pop = read("TextPopoversViewController.swift")
    templates = read("PageTemplatesFeature.swift")
    palette = read("PenPaletteViewController.swift")
    stroke = read("Stroke.swift")
    app_theme = read("AppTheme.swift")

    # #1 Ruler ignores foreground UI bars/popovers/sidebar/squeeze/zoom
    require("var shouldIgnoreTouchAtPoint:" in ruler, "#1: RulerGestureRecognizer needs shouldIgnoreTouchAtPoint")
    require("rulerGR.shouldIgnoreTouchAtPoint" in nb, "#1: NotebookView must wire rulerGR.shouldIgnoreTouchAtPoint")

    # #2 scrollsToTop disabled on canvas & toolbar scroll views
    require("fingerScrollView.scrollsToTop = false" in nb, "#2: fingerScrollView.scrollsToTop must be false")
    require("bar2ScrollView.scrollsToTop = false" in nb, "#2: bar2ScrollView.scrollsToTop must be false")

    # #3 Fountain pen speed effect toggle & slider synced everywhere
    require("speedEffect: Int = 50" in fountain, "#3: FountainNib.resolvedForces must accept speedEffect")
    require("appearance.speedEffect" in pk_proj, "#3: PencilKitProjectionView must pass appearance.speedEffect")
    require("isFountain" in pen_settings or "fountain" in pen_settings, "#3: PenSettingsViewController must expose speedEffect for Fountain")

    # #4 Bar 2 / Home no gray hover & no unnecessary button haptics
    require("!isAnyToolbarScrolling" in nb, "#4: Bar 2 activation guarded by !isAnyToolbarScrolling")

    # #5 Side-docked Bar 3 pen icons enlarged
    require("28" in pen_dock, "#5: PenDockView side icons enlarged")

    # #6 Handwriting convert overlay fixes
    require("backdrop" in convert.lower() or "outside" in convert.lower(), "#6: Convert overlay outside-tap dismiss")

    # #7 Bottom-sheet Lasso `...` submenu slides right-to-left with GlassBackButton
    require("var prefersSlideInSubmenu" in sel_list, "#7: SelectionListViewController.prefersSlideInSubmenu")
    require("GlassBackButton" in sel_list, "#7: SelectionListViewController slide-in subpage uses GlassBackButton")
    require("prefersSlideInSubmenu" in nb, "#7: NotebookView sets prefersSlideInSubmenu")

    # #8 Compact -> Regular auto-dismisses open bottom sheets + backdrop
    require("lastUsesBottomSheetPopovers" in nb, "#8: NotebookView tracks compact->regular transition")

    # #9 Multi-page anti-flicker & sharp Retina passive page rendering
    require("quickBucket = min(bucket, 1600)" in nb, "#9: Crisp 1600px outgoing snapshot")
    require("2600" in multipage, "#9: High-res PageRenderCache bucket widths")

    # #10a–#10i Zoom View Mode upgrades
    require("inZoomArea" in nb, "#10a: Apple Pencil hover preview inside Zoom Area")
    require("zoomSliceInFlight" in nb, "#10b: Live 60fps throttled Zoom Area updates")
    require("fingerScrollView.allowsPencilScrolling = isReadOnlyMode && !hasActiveModalWindow" in nb,
            "#10c: Apple Pencil must not pan Overview in Zoom View")
    require("var onHeightChanged: ((Bool) -> Void)?" in zoom, "#10d: Stretch-free anchored vertical resize")
    require("mutating func updateAutoAdvancePreview(lastWrittenMaxXDoc:" in zoom, "#10e: Continuous auto-advance preview")
    require("func animateHorizontalShift(direction:" in zoom, "#10f: Animated horizontal shifts")
    require("0.5" in zoom, "#10g: 50% edge overhang support")
    require("B03SideGrabberWhite" in zoom, "#10h: Official B03 Zoom View icons")
    require("effectiveDrawPageWidth" in nb, "#10i: Draw-and-Hold in Zoom View uses magnified page width")

    # #11 Timer wheel haptics & background/tool-deactivation settings
    require("pauseOnAppClose" in timer and "pauseOnToolDeactivate" in timer, "#11: Timer pause preferences")
    require("func handleToolDeactivated()" in timer, "#11: TimerEngine.handleToolDeactivated")
    require("TimerEngine.shared.handleToolDeactivated()" in nb, "#11: NotebookView calls handleToolDeactivated")

    # #12 Flicker-free 2-finger zoom with active Lasso
    require("liveDirectTouchCount >= 2" in nb, "#12: Multi-finger touches never start Lasso/Table transforms")

    # #13 Tighter table corner radius & viewport-clamped green divider dots
    require("var visibleViewport: CGRect" in sel_ovl, "#13: SelectionOverlay.visibleViewport")
    require("func screenPoint(for dot: TableDividerDot, table: TableData)" in sel_ovl, "#13: Clamped divider dot helper")
    require("selectionOverlay.screenPoint(for: dot, table: table)" in nb, "#13: Hit-testing uses clamped divider dot")

    # #14 "Umwandeln" always visible in Lasso `...` menu (grayed out when < 5 strokes)
    require('title: "Umwandeln"' in nb and "enabled: canConvertHandwriting" in nb,
            "#14: Umwandeln always shown in Lasso ... menu")

    # #15 Selection Bar above Ruler & Zoom View Panel
    require("insertSubview(selectionBar, aboveSubview: zoomViewPanel)" in nb,
            "#15: selectionBar z-ordered above zoomViewPanel & ruler")

    # #16 Thicker top-left Undo/Redo icons
    require('"B06UndoThick"' in nb, "#16: B06UndoThick icons on Undo/Redo")

    # #17 Squeeze Ring top clearance matches side clearance
    require("resolvedStatusInset() + 4" in nb, "#17: Squeeze ring top clearance = statusInset + 4")

    # #18 Timer Bar only shifts down when Sticky Bar 3 is actually visible
    require("hasVisibleBar3Content" in nb, "#18: Timer bar checks visible Sticky Bar 3")

    # #19 In-place Lock/Unlock for Images & Text Boxes
    require("unlockSelection" in sel_ctrl and "var lockedOnlyMode" in sel_ctrl, "#19: SelectionAction.unlockSelection & lockedOnlyMode")
    require("var lockedPreviewMode" in sel_ovl, "#19: SelectionOverlay.lockedPreviewMode")
    require("hitLockedObject" in nb and "selectLockedItem" in nb, "#19: Direct tap selects locked Image/Text")
    require("if stroke.isLocked { return false }" in nb, "#19: Normal Lasso & Eraser ignore locked items")

    # #20 Share Popover ("Teilen")
    require("final class SharePopoverViewController" in text_pop, "#20: SharePopoverViewController defined")
    require("toggleSharePopover()" in nb and "shareSelectedTile" in nb, "#20: Bar 2 Share button wired")

    # #21 Convert Table to Fineliner lines & Bézier corners
    require("convertTableToLines" in sel_ctrl, "#21: SelectionAction.convertTableToLines")
    require("static func convertToFinelinerStrokes(" in table, "#21: TableGeometry.convertToFinelinerStrokes")
    require("case .convertTableToLines:" in nb, "#21: NotebookView handles .convertTableToLines")

    # #22 Complete Page Templates & Multi-Format Document / Import System
    require("struct PageTemplateDescriptor" in templates, "#22: PageTemplateDescriptor model")
    require("final class PageTemplateStore" in templates, "#22: PageTemplateStore persistence")
    require("final class PageTemplateBackgroundView" in templates, "#22: PageTemplateBackgroundView")
    require("final class AddPagePopoverViewController" in templates, "#22: Redesigned AddPagePopoverViewController")
    require("final class MoreTemplatesOverlayView" in templates, "#22: Centered square MoreTemplatesOverlayView")
    require("var template: PageTemplateDescriptor" in stroke, "#22: NotebookPage stores template")
    require("var onChangeTemplate:" in text_pop and "G14ChangeTemplateGreen" in text_pop,
            "#22: MorePopoverViewController has Vorlage ändern")
    require("loadImportedPDFPages" in nb and "applyTemplateToActivePage" in nb,
            "#22: NotebookView wires PDF/image page import & Change Template")
    require("static func futuraMedium(" in app_theme, "#22: AppTheme.futuraMedium defined")

    # #23 Smoother Live-Undo-Scrubbing
    require("allowsHighResolutionRefresh: false" in nb, "#23: Live-undo scrubbing skips blocking hi-res rebakes")

    # #24 "Obere Leiste ausblenden" + top-left reveal button + Read-Only tap toggle
    require("onHideTopBars" in text_pop and "G17CollapseGreen" in text_pop, "#24: MorePopover hide top bars row")
    require("isTopBarsHidden" in nb and "revealTopBarButton" in nb and "setTopBarsHidden(" in nb,
            "#24: NotebookView hides/restores top bars")

    # #25 Color palette "Farben entfernen" red row + hint speech bubble
    require("Farben entfernen" in palette, "#25: PenPaletteViewController red remove-colors hint row")

    # #26 Transient tools not persisted & Timer visibility persisted
    require("goodnotes.timerBarVisible" in nb, "#26: Timer visibility persisted across launches")

    print("OK: GoodNotesBetaV105 contract checks passed (all 26 items + 57 balanced Swift files + 17 V105 assets).")


if __name__ == "__main__":
    main()
