#!/usr/bin/env python3
"""V151 source contracts.

V151 (#4): every physical size (pen width, table line width, text box font /
border / inset / corner radius) is derived from the ACTIVE page's real physical
width in millimetres instead of a hardcoded 148 mm / 720 pt convention — the
sizes are physically equal across page formats with A5 (148 mm) as the exact
legacy reference.
V151 (#2): the green zoom box auto-advance keeps the written ink ~15% from the
box's left edge and the box may overhang page edges up to 75% of its width /
height.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "151", f"VERSION must be 151, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV151.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, f"no Swift sources found under {SRC}"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV151App.swift"
assert app.is_file(), "V151 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
text = (SRC / "TextToolPreferences.swift").read_text()
stroke = (SRC / "Stroke.swift").read_text()
tessellator = (SRC / "MetalStrokeTessellator.swift").read_text()
projection = (SRC / "PencilKitProjectionView.swift").read_text()
cache = (SRC / "VectorStrokeCache.swift").read_text()
document = (SRC / "MultiPageDocument.swift").read_text()
scene = (SRC / "MetalPageScene.swift").read_text()

# ---- #4: one physical-width source of truth, set ONLY via InkGeometry.setPage ----
assert "static var pageWidthMM: CGFloat = 148" in stroke, "InkGeometry.pageWidthMM missing"
assert "static func setPage(_ template: PageTemplateDescriptor)" in stroke, "InkGeometry.setPage missing"
assert "pageAspect = template.aspectRatio" in stroke
assert "template.physicalSizeMM.width" in stroke
assert "InkGeometry.pageAspect =" not in notebook, "setPage must be the only writer of pageAspect"

# The legacy width expressions divided the stored mm by the literal 148 (A5
# width) instead of the active page's real width. None may remain in a live
# render path; remaining "148" mentions are intentional A5 reference constants
# (pageAspect default, displaySize base, docWidthMM fallbacks) and comments.
for path, source in (("NotebookView.swift", notebook),
                     ("PencilKitProjectionView.swift", projection),
                     ("VectorStrokeCache.swift", cache),
                     ("MetalStrokeTessellator.swift", tessellator),
                     ("PencilGrain.swift", (SRC / "PencilGrain.swift").read_text()),
                     ("SelectionGeometry.swift", (SRC / "SelectionGeometry.swift").read_text()),
                     ("TableModel.swift", (SRC / "TableModel.swift").read_text()),
                     ("MultiPageDocument.swift", document)):
    assert "/ 148) *" not in source, f"{path} still divides by the literal 148"
    assert "/ 148.0) *" not in source, f"{path} still divides by the literal 148.0"

# ---- #4: the canonical width formula (physical mm -> active page -> display width) ----
for path, source in (("PencilGrain.swift", (SRC / "PencilGrain.swift").read_text()),
                     ("SelectionGeometry.swift", (SRC / "SelectionGeometry.swift").read_text()),
                     ("NotebookView.swift", notebook),
                     ("PencilKitProjectionView.swift", projection)):
    assert "InkGeometry.pageWidthMM" in source, f"{path} must size from InkGeometry.pageWidthMM"

# ---- #4: caches key on the page width so a format change can never reuse stale geometry ----
assert "widthMilli" in cache, "VectorStrokeCache key must include the page width"
assert "widthMilli" in tessellator, "MetalStrokeGeometryCache key must include the page width"
assert "widthKey" in projection, "PencilKitProjectionView cache key must include the page width"
assert "widthBucket" in tessellator, "baked text textures must be keyed by page width"
assert "pageWidthMMOverride" in scene, "MetalPageScene needs the offscreen snapshot width override"

# ---- #4: text boxes follow the same physical mapping, A5 keeps the 720 pt basis ----
assert "static func referenceWidth(forPageWidthMM mm: CGFloat) -> CGFloat" in text
assert "PencilKitProjectionView.referenceSize.width * max(1.0, mm) / 148.0" in text
assert "static var referenceWidth: CGFloat { referenceWidth(forPageWidthMM: InkGeometry.pageWidthMM) }" in text
assert "static var minWidthRatio: CGFloat { minimumWidthRef / referenceWidth }" in text
assert "static func draw(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect," in text
assert "widthMM: CGFloat = InkGeometry.pageWidthMM" in text
assert "frame.width / referenceWidth(forPageWidthMM: widthMM)" in text
assert "TextBoxGeometry.draw(stroke, in: ctx, frame: frame, widthMM: widthMM)" in document

# ---- #2: green-box auto-advance framing + page-edge overhang limit ----
assert "autoAdvancePreviewFraction = 0.35 * visibleFraction" in zoom
assert "previewW * 0.15" in zoom, "auto-advance must keep written ink ~15% from the box edge"
assert "static let edgeOverhangFraction: CGFloat = 0.75" in zoom
assert "static let edgeOverhangFraction: CGFloat = 0.50" not in zoom
assert "Self.edgeOverhangFraction" in zoom  # clamp / canShiftRight consume the constant

# ---- #1: over-limit release follower must not depend solely on presentation==model ----
assert "let stillAndQuiet = !moved && !caActive" in notebook
assert "(atModel || (stillAndQuiet && elapsed > 0.3))" in notebook
assert "let hardCapExceeded = elapsed > 5.0" in notebook  # cap remains as backstop

# ---- #5: geometry is primed when the scroll view attaches to its window ----
assert "primeCanvasGeometryOnWindowAttach" in notebook
assert "updatePencilKitSurfaceGeometry" in notebook
assert "renderMetalPageRectInSelf" in notebook

print("OK: V151 source contracts; no iPad runtime validation")
