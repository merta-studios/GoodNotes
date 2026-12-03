#!/usr/bin/env python3
"""V152 source contracts.

V152 (#1):   gesture start freezes the scroll view at its PRESENTATION position, so
             ink and paper can never disagree for a frame (the ~1 ms flash back to
             the old position).
V152 (#3):   passive pages above/below the focused one are rebuilt whenever the
             window or document geometry changes (multitasking resize) — no stale
             positions until an unrelated scroll.
V152 (#4):   `displaySize(for:)` has NO max/min width clamps any more: every page
             format maps 1 mm to exactly `basePageWidth / 148` points, so the grid /
             ruling is physically identical on 7x7 cm and 50x50 cm (A5 unchanged).
V152 (P2):   Zoom-Übersicht follow-ups — return lines marked inside the green box,
             automatic margin position on own "Mit Rand" templates, reachable document
             end, width-based return-line reset, grip snapping, correct two-page
             compositing, persisted bar heights, session-only two-line zoom and the
             settings-button toggle.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "152", f"VERSION must be 152, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV152.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV152App.swift"
assert app.is_file(), "V152 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()

# ---- #1: presentation freeze at gesture start ----
assert "private func freezeFingerScrollViewAtPresentation()" in notebook, \
    "V152 (#1) presentation freeze missing"
assert "freezeFingerScrollViewAtPresentation()\n            cancelPaperMotionForGesture()" in notebook, \
    "freeze must run before the paper-motion cancel at gesture start"
assert "fingerScrollView.layer.removeAllAnimations()" in notebook
assert "-presentation.bounds.origin" in notebook, \
    "the gesture anchor must be seeded from the VISIBLE offset"

# ---- #3: passive pages rebuilt on geometry changes ----
assert "lastVisibleBandKey = -1" in notebook, "passive rebuild invalidation missing"
assert "V152 (#3)" in notebook

# ---- #4: no clamps in displaySize any more ----
start = notebook.index("private func displaySize(for template: PageTemplateDescriptor) -> CGSize {")
end = notebook.index("private var documentLayout: DocumentPagesLayout", start)
display = notebook[start:end]
assert "maxW" not in display and "minW" not in display, \
    "the physical-size clamps must be gone (50x50 cm grid was drawn too small)"
assert "let scale = baseW / 148.0" in display
assert "let w = max(1, mm.width * scale)" in display

# ---- P2 #1/#5: return lines inside the green box + grip snapping ----
assert "boxMarginLineLayer" in zoom and "boxRightMarginLineLayer" in zoom, \
    "green box must also mark the return lines"
assert "lineBottom > lineTop" in zoom, "grips must snap to the line's visible extent"

# ---- P2 #2/#4: template margin default + width-based reset ----
assert "var standardWritingMarginMM: CGFloat?" in templates, \
    "own 'Mit Rand' templates need a standard writing margin"
assert "lastReturnLinePageWidth" in notebook, \
    "same width keeps the lines, different width resets them"
assert "standardWritingMarginMM" in notebook

# ---- P2 #3: document end reachable while the Zoom View is open ----
assert "zoomPanelCoverage" in notebook, "bottom inset must account for the zoom panel"
assert "lastFingerCanvasRect = .zero\n        syncFingerScrollViewGeometry()" in notebook, \
    "toggling the Zoom View must re-apply the resting insets"

# ---- P2 #6: correct two-page compositing ----
assert "zoomNeighborStateKey" in notebook and "scheduleZoomNeighborFullBake" in notebook
assert "zoomCommittedSliceKey" in notebook, \
    "a delivered crisp slice must never be clobbered by a weaker composite"
assert "PageTemplateRenderer.draw(template: pages[idx].template, in: ctx, frame: dest)" in notebook, \
    "a neighbour without a baked image must draw its OWN template, not a flat color"

# ---- P2 #7: bar heights persisted, zoom level session-only ----
assert "goodnotes.zoomPanelAreaHeight" in zoom and "goodnotes.zoomPanelPalmRestHeight" in zoom
assert "persistBarHeightsIfValid" in zoom, "bar drags must persist their finished heights"
assert "deriveTwoLineZoomWidth" in notebook and "twoLineDerived: true" in notebook, \
    "first activation after launch must derive a two-line zoom"
assert "hasZoomViewBeenActivated" in notebook

# ---- P2 #8: settings button toggles its window shut ----
assert "hitsBubbleControl" in notebook, \
    "a tap on the covered opener button must close the settings window"

print("OK: V152 source contracts")
