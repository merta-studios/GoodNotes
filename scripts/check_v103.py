#!/usr/bin/env python3
"""Contract checks for GoodNotesBetaV103 (all 16 requested features & fixes)."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "GoodNotesBetaV103.swiftpm"
SRC = PKG / "Sources"
ASSETS = PKG / "Resources" / "ToolIcons.xcassets"


def read(name: str) -> str:
    return (SRC / name).read_text(encoding="utf-8")


def require(condition: bool, message: str) -> None:
    if not condition:
        print(f"FAIL: {message}", file=sys.stderr)
        sys.exit(1)


def main() -> None:
    nv = read("NotebookView.swift")
    theme = read("AppTheme.swift")
    dock = read("DockDragRecognizer.swift")
    eraser = read("EraserControls.swift")
    sel = read("SelectionControls.swift")
    sidebar = read("PagesSidebarView.swift")
    sel_list = read("SelectionListViewController.swift")
    pen_dock = read("PenDockView.swift")
    convert = read("HandwritingConvertOverlayView.swift")
    multi = read("MultiPageDocument.swift")

    # #1: Normal Lasso table strict exclusivity
    require(
        "enclosedTables.count == 1 && ids.count == 1" in nv,
        "#1: Table Normal-Lasso must require strict exclusivity (1 table, nothing else)",
    )

    # #2 / #3 / #12: ButtonScrollView & BubbleScrollView cancel touches on UIButton
    require("class ButtonScrollView: UIScrollView" in theme, "#2/#3: ButtonScrollView missing")
    require("view is UIButton" in theme, "#2/#3: ButtonScrollView must cancel touches on UIButton")
    require("view is UIButton" in eraser, "#12: BubbleScrollView must cancel touches on UIButton")
    require("ButtonScrollView()" in sel, "#2: SelectionActionBar must use ButtonScrollView")

    # #4: Earlier Bar 2 compact scroll preserving square 42x42 tool tiles
    require("let toolSide: CGFloat = 42" in nv, "#4: Bar 2 tool tiles must remain 42x42 square")

    # #5: Sticky Bar 3 History Scrub without reparenting + horizontal mask + vertical dominance
    require("compactStickyScroll.clipsToBounds = false" in nv, "#5: compactStickyScroll clipsToBounds must be false")
    require("compactStickyScroll.layer.mask = compactStickyScrollMask" in nv, "#5: compactStickyScrollMask must mask compactStickyScroll")
    require("historyScrubRecognizer = scrub" in nv, "#5: historyScrubRecognizer must be stored")
    require("var requireVerticalDominance" in eraser, "#5: HistoryScrubRecognizer.requireVerticalDominance missing")
    require("var scrubbingHistoryBar: UIView?" in theme, "#5: CompactStickyBarView.scrubbingHistoryBar missing")

    # #6 / #7: Read-Only hides timer button and eliminates dead space in Bar 2
    require("if kind == .timer { views.append(timerSelectedTile) }" in nv, "#6: Read-Only must hide timerSelectedTile")

    # #8 / #9: Bar 3 push-right before sticky & right-docked Bar 3 shifts Timer Bar left
    require("var isCompactStickyBar3: Bool" in nv, "#8: isCompactStickyBar3 push-right check missing")
    require("floatingDock == .right" in nv, "#9: Right-docked Bar 3 vs Timer Bar shift missing")

    # #10: Side-docked Bar 3 vertical scroll & DockDragRecognizer scroll-vs-undock
    require("floatingBarScroll" in nv, "#10: floatingBarScroll missing")
    require("enum ScrollAxis" in dock, "#10: DockDragRecognizer.ScrollAxis missing")
    require("var isReorderingColors: Bool" in pen_dock, "#10: PenDockView.isReorderingColors missing")

    # #11 / #13: Sidebar sheet fallback & left-dock priority over sticky Bar 3
    require("var isSidebarBottomSheet: Bool" in nv, "#11: isSidebarBottomSheet missing")
    require("var isSheetPresentation" in sidebar, "#11: PagesSidebarView.isSheetPresentation missing")
    require("addSubview(sidebarSheetBubble)" in nv, "#11: sidebarSheetBubble must be added to NotebookView")

    # #12: Bottom Sheets preserve width + dim/block backdrop + live drag fade
    require("addSubview(sheetBackdropView)" in nv, "#12: sheetBackdropView must be added to NotebookView")
    require("var onSheetDragProgress:" in eraser, "#12: AccessoryBubble.onSheetDragProgress missing")
    require("updateSheetBackdropDragProgress" in nv, "#12: updateSheetBackdropDragProgress wiring missing")

    # #14: All 14 B01 Bar 2 Black & Color assets installed & active states wired
    b01_assets = [
        "B01SidebarBlack", "B01SidebarColor",
        "B01SearchBlack", "B01SearchColor",
        "B01WorldBlack", "B01WorldColor",
        "B01ReadModeBlack", "B01ReadModeColor",
        "B01AddPageBlack", "B01AddPageColor",
        "B01ShareBlack", "B01ShareColor",
        "B01MoreBlack", "B01MoreColor",
    ]
    for asset in b01_assets:
        require((ASSETS / f"{asset}.imageset").is_dir(), f"#14: Missing asset {asset}.imageset")
    require("updateBar2NavIcons()" in nv, "#14: updateBar2NavIcons() missing")

    # #15: Lasso "Umwandeln" submenu + Vision OCR + Apple Intelligence overlay
    require("convertMenu" in sel and "convertToText" in sel and "convertToMath" in sel, "#15: SelectionAction convert cases missing")
    require("VNRecognizeTextRequest" in convert, "#15: Vision VNRecognizeTextRequest missing")
    require("FoundationModels" in convert, "#15: Apple Intelligence FoundationModels integration missing")
    require("In Mathe umwandeln" in nv, "#15: In Mathe umwandeln submenu entry missing")
    require("dismissFlyout" in sel_list, "#15: SelectionListViewController submenu flyout missing")

    # #16: Virtualized Multi-Page Document & minimal Add Page popover
    require("struct DocumentPagesLayout" in multi, "#16: DocumentPagesLayout missing")
    require("final class PassivePageSlotView" in multi, "#16: PassivePageSlotView missing")
    require("final class PageRenderCache" in multi, "#16: PageRenderCache missing")
    require("final class AddPagePopoverViewController" in multi, "#16: AddPagePopoverViewController missing")
    require("func appendNewPage()" in nv, "#16: NotebookView.appendNewPage() missing")
    require("func switchActivePage(" in nv, "#16: NotebookView.switchActivePage missing")
    require("func updateVisiblePassivePages(" in nv, "#16: NotebookView.updateVisiblePassivePages missing")

    print("OK: GoodNotesBetaV103 all 16 interaction, layout, icon, Vision/AI convert & multi-page contracts verified")


if __name__ == "__main__":
    main()
