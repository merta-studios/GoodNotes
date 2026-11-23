"""V59 build fix: no conditional casts to CoreFoundation types.

`layer.contents` is `Any?`. Casting it with `as? CGImage` is a hard Swift error
("Conditional downcast to CoreFoundation type 'CGImage' will always succeed"),
which made the Playgrounds app fail to build in V58. This check fails on that
pattern anywhere in the sources, and verifies that the layer comparison uses the
bitmap the view assigned itself.

These are source contracts, not a compile and not an iPad test.
"""
from pathlib import Path
import re

root = Path(__file__).resolve().parent.parent
version = (root / "VERSION").read_text().strip()
p = root / f"GoodNotesBetaV{version}.swiftpm/Sources"
sources = sorted(p.glob("*.swift"))
assert sources, "no Swift sources found"
source = (p / "NotebookView.swift").read_text()

# --- The build error must not come back anywhere ---------------------------
# A conditional/forced cast from an Any/AnyObject context to a CoreFoundation
# class or struct is diagnosed as always-succeeding (and `as!` may crash).
cf_types = ("CGImage", "CGColor", "CGPath", "CGContext", "CGLayer",
            "UIColor", "UIFont", "UIImage", "UIBezierPath", "CTLine")
offenders = []
for file in sources:
    text = file.read_text()
    for type_name in cf_types:
        for pattern in (rf"as\?\s*{type_name}\b", rf"as!\s*{type_name}\b"):
            for match in re.finditer(pattern, text):
                line = text[:match.start()].count("\n") + 1
                offenders.append(f"{file.name}:{line} {match.group(0)}")
assert not offenders, "CoreFoundation casts must be avoided:\n" + "\n".join(offenders)

# The specific V58 regression: comparing `layer.contents` by casting it.
assert "pageBackingContentsMatch" not in source
assert "as? CGImage" not in source and "as! CGImage" not in source

# --- The replacement: identity of the bitmap this view assigned ------------
assert "private var pageBackingShownImage: CGImage?" in source
match_fn = source[source.index("private func pageBackingShows("):
                  source.index("/// Position the composited page layer.")]
assert "return shown === image" in match_fn
assert "layer.contents" not in match_fn, \
    "the comparison must not read layer.contents at all"
layout = source[source.index("private func layoutPageBacking()"):
                source.index("private func pageBackingDidChange()")]
assert "let displayed: CGImage? = showsBacking ? pageBackingImage : nil" in layout, \
    "the optional must be typed so the assignment is unambiguous"
assert "pageBackingShownImage = displayed" in layout
assert "CATransaction.setDisableActions(true)" in layout

# --- Related correctness kept from V58 ------------------------------------
sweep = source[source.index("private func drawErasedSweep("):
               source.index("    /// Paint only ink that the composited page layer does not contain:")]
assert "for pieces in eraserWorkingStrokes.values {" in sweep
assert "changedMarkers = true" in sweep

# No state that is only ever written: the two V58 leftovers are gone.
assert "transformPreviousSelectionRect" not in source
assert "transformLiveInvalidRect" not in source

# --- Version integration -------------------------------------------------
assert (root / "GoodNotesBetaV58.swiftpm").exists() is False, \
    "only one Playgrounds project may remain"
assert 'struct GoodNotesBetaV59App: App' in (p / "GoodNotesBetaV59App.swift").read_text()
for name in ("NoteFold", "NoteUnfold"):
    assert (root / f"GoodNotesBetaV{version}.swiftpm/Resources/ToolIcons.xcassets/"
            f"{name}.imageset/{name}.png").stat().st_size > 8000

print("OK: V59 build fix (no CoreFoundation conditional casts, typed layer "
      "contents comparison); NOT a compile and NOT a device test")
