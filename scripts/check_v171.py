#!/usr/bin/env python3
"""V171 source contracts."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "171", f"VERSION must be 171, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV171.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

for path in sorted(SRC.glob("*.swift")):
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV171App.swift"
assert app.is_file() and "struct GoodNotesBetaV171App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
sidebar = (SRC / "PagesSidebarView.swift").read_text()
table_model = (SRC / "TableModel.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
scene = (SRC / "MetalPageScene.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
popovers = (SRC / "TextPopoversViewController.swift").read_text()
dyn_popover = (SRC / "DynamicPointDeletePopover.swift").read_text()
theme = (SRC / "AppTheme.swift").read_text()

# #1 & #2 & #18 ink engine
assert "pow(strength, 0.72)" in grain
assert "appendFan(" in tess
assert "isPredictedTail" in tess and "widthMM" in tess and "widthMM" in scene
assert "applyHoverStartRamp" in tess

# #3, #4, #5, #7, #8, #9, #15 UI transitions, notices, sheets & popovers
assert "captureCanvasTransitionSnapshot" in notebook and "animatePageCountTransition" in notebook
assert "bounds.midX - pillW / 2" in notebook
assert "pendingViewportShiftKind = .sidebar" in notebook
assert "bounds.width < 600" in notebook
assert "usesFullScreenHeight" in notebook
assert "PencilSwitch" in popovers and "categoryIconSpec" in popovers
assert "PencilSwitch" in theme and "Bar1TabControl" in theme

# #10 & #14 app-styled bubble popups & haptics
assert "final class BubbleConfirmPopoverViewController" in dyn_popover
assert "final class BubbleTextInputPopoverViewController" in dyn_popover
assert "onRequestConfirmDeletePage" in sidebar and "onRequestRenameOutline" in sidebar

# #11 multi-cell table merge & dimmed removed divider preview
assert "let cells: Set<CellCoord>" in table_model
assert "page.strokes[idx].tableData?.dimmedDivider = divider" in notebook

# #12 handwriting convert routing
assert "ist in dieser Beta nicht" not in notebook
assert "case .convertToHandwriting:\n            presentHandwritingConvertOverlay()" in notebook

# #13 immediate text box focus
assert "textEditorView.becomeFirstResponder()" in notebook
assert "if !newlyCreated, let currentIdx = indexOfStroke(withID: id)" in notebook

# #16 real functional Bar 1 tabs
assert "bar1AddTabButton" in notebook and "switchBar1Tab(" in notebook and "addBar1TabTapped" in notebook

# #17 atomic multitasking resize
assert "UIView.performWithoutAnimation(syncAllNow)" in notebook
assert "renderMetalPageRectInSelf(targetFrame, syncWithTransaction: true)" in notebook

print("check_v171: all V171 source contracts passed")
