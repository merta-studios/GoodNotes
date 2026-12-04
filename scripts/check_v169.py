#!/usr/bin/env python3
"""V169 source contracts."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "169", f"VERSION must be 169, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV169.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

for path in sorted(SRC.glob("*.swift")):
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV169App.swift"
assert app.is_file() and "struct GoodNotesBetaV169App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
sidebar = (SRC / "PagesSidebarView.swift").read_text()
stroke = (SRC / "Stroke.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
brush = (SRC / "BrushNib.swift").read_text()
fountain = (SRC / "FountainNib.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()
popovers = (SRC / "TextPopoversViewController.swift").read_text()

# #1, #5, #6, #8, #9, #10, #12, #13 in NotebookView
assert "closedDockedSidebar" in notebook
assert "cancelActiveScrollAnimationsForDocumentMutation" in notebook
assert "recomputePanForActivePage" in notebook
assert "willScrollToVisible" in notebook
assert "!isAnimatingPageJump" in notebook
assert "UIDeferredMenuElement.uncached" in notebook
assert "copiedPagePasteboardGen" in notebook
assert "let side = min(740, max(360, min(safeW, safeH) * 0.88))" in notebook
assert "private func presentSidebarPageMenu(" in notebook
assert "private func deleteObjects(in categories: Set<PageObjectCategory>, onPageAt index: Int)" in notebook
assert "private func clearPage(at index: Int)" in notebook

# #4, #7, #10, #11, #13 in PagesSidebarView
assert "pagesBodyContainer.addSubview(controlsRow)" in sidebar
assert "private var sectionSlideToken: UInt64 = 0" in sidebar
assert "var onRequestPageMenu: ((Int, UIView, UIView) -> Void)?" in sidebar
assert "let bmSide: CGFloat = w < 100 ? 27 : 31" in sidebar

# #9, #12, #13 in companion files
assert "enum PageObjectCategory" in stroke
assert "final class SidebarPageMenuPopoverViewController" in popovers
assert "onDeleteSelectedObjectCategories" in popovers
assert "hasCopiedNotebookPage" in templates

# #2, #3 ink engine fixes
assert "baseWidthRef: CGFloat = 9.0" in brush
assert "baseWidthRef: CGFloat = 9.0" in fountain
assert "referenceScale: CGFloat = 1.0" in fountain
assert "baseWidthRef: baseWidth" in tess
assert "float4 crayon_fragment(" in shaders

print("check_v169: all V169 source contracts passed")
