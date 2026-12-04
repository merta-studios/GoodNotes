#!/usr/bin/env python3
"""V168 source contracts."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "168", f"VERSION must be 168, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV168.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

for path in sorted(SRC.glob("*.swift")):
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV168App.swift"
assert app.is_file() and "struct GoodNotesBetaV168App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
sidebar = (SRC / "PagesSidebarView.swift").read_text()
stroke = (SRC / "Stroke.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
brush = (SRC / "BrushNib.swift").read_text()
fountain = (SRC / "FountainNib.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()
popovers = (SRC / "TextPopoversViewController.swift").read_text()
zoom_feature = (SRC / "ZoomViewFeature.swift").read_text()

# #1, #2, #9, #10, #12 in PagesSidebarView
assert "if index == activePageIndex {\n            return\n        }" in sidebar
assert "private static let fixedA5Aspect: CGFloat = 210.0 / 148.0" in sidebar
assert "withDuration: 0.34,\n            delay: 0,\n            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]" in sidebar
assert "backgroundColor = .clear" in sidebar and "private let cornerRadius: CGFloat = 3.5" in sidebar
assert "private let bookmarkButton = UIButton(type: .custom)" in sidebar
assert "var onToggleBookmark: ((Int) -> Void)?" in sidebar

# #3, #4, #8, #10, #11, #12 in NotebookView & companion files
assert "private var sidebarAnimToken: UInt64 = 0" in notebook
assert "private var zoomOutFloorRatchet: CGFloat = 1.0" in notebook
assert "private func hasTopLeftWindowControls() -> Bool" in notebook
assert "private var effectiveMinimumZoom: CGFloat" in notebook
assert "zoomMaxPageWidthNorm" in notebook
assert "maxWidthNorm: CGFloat? = nil" in zoom_feature
assert "case pasteboard" in templates and "case .pasteboard:" in notebook
assert "var isBookmarked: Bool = false" in stroke
assert "onToggleBookmark" in popovers

# #5, #7 ink engine fixes
assert "private static func ellipseSupportOffset(" in tess
assert "let uprightScale = 0.86 + 0.28 * sqrt(strength)" in grain
assert "float press = pow(strength, 0.86f);" in shaders
assert "let smoothLength: CGFloat = 11.5" in brush
assert "let smoothLength: CGFloat = 11.5" in fountain

print("check_v168: all V168 source contracts passed")
