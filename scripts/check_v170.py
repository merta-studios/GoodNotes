#!/usr/bin/env python3
"""V170 source contracts."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "170", f"VERSION must be 170, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV170.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

for path in sorted(SRC.glob("*.swift")):
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV170App.swift"
assert app.is_file() and "struct GoodNotesBetaV170App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
sidebar = (SRC / "PagesSidebarView.swift").read_text()
stroke = (SRC / "Stroke.swift").read_text()
table_model = (SRC / "TableModel.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
popovers = (SRC / "TextPopoversViewController.swift").read_text()
dyn_popover = (SRC / "DynamicPointDeletePopover.swift").read_text()
sel_controls = (SRC / "SelectionControls.swift").read_text()
theme = (SRC / "AppTheme.swift").read_text()

# #1, #2 ink engine
assert "thinFloor" in shaders
assert "pressureVisibilityGate" in (SRC / "PencilGrain.swift").read_text()
assert "buildFountainRibbon" in tess and "buildBrushRibbon" in tess

# #4, #6, #11, #16, #17 in NotebookView & AppTheme
assert "bar1TabsScrollView" in theme and "bar1TabsScrollView" in notebook
assert "final class Bar1TabControl" in notebook
assert "Platzhalter " in notebook
assert "startOwnedGlide(toOffset: to, zoom: curZoom, duration: duration)" in notebook
assert "dismissAllOpenPopovers(animated: true, restorePreparedTool: true)" in notebook

# #5, #7, #8, #9, #15 in Sidebar, Stroke, Popovers
assert "var outlineTitle: String? = nil" in stroke
assert "updateFilterButtonTitle()" in sidebar
assert "var onBeginDrag: (() -> Void)?" in sidebar
assert "outlineScrollView" in sidebar and "outlineLabel" in sidebar
assert "B02AddToOutlineGreen" in popovers
assert "B03OpenInNewWindowGreen" in popovers
assert "G15ExportPageGreen" in popovers
assert "G17CollapseGreen" in popovers

# #12 table combine/restore & delete badge clamp
assert "struct TableRemovedDivider" in table_model
assert "func canCombineDivider(" in table_model
assert "func hitTestInteriorDivider(" in table_model
assert "final class TableDividerActionPopoverViewController" in dyn_popover
assert "promptTableDividerAction(" in notebook
assert "tableDeleteHapticActive" in notebook

# #14 single convert-to-handwriting action
assert "convertToHandwriting" in sel_controls
assert "G31ConvertHandwritingGreen" in sel_controls
assert "case .convertToHandwriting:" in notebook

print("check_v170: all V170 source contracts passed")
