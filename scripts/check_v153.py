#!/usr/bin/env python3
"""V153 source contracts.

V153 (#1 revert + re-fix): The V152 presentation freeze is GONE — it read
             `fingerScrollView.layer.presentation()` and wrote that (sometimes
             stale/bouncing) value into the scroll MODEL on every gesture
             start, which made the page jump to unrelated positions (even the
             document start). The ~1 ms flash is instead fixed model-safely:
             `cancelPaperMotionForGesture` anchors the model to the visible
             paper rect via `PaperMotionCoordinator.displayedRect` (the same
             presentation source the per-frame consumers use), only while a
             motion system owns the visuals, with a 400 pt sanity cap.
V153 (P2 #1): return-line marks inside the green box are ALWAYS visible —
             clamped to the nearest box edge when the line lies outside.
V153 (P2 #2): the return-line reset keys on the FULL template signature
             (pattern + physical size + standard margin), so switching between
             "Mit Rand" and borderless templates at the SAME width resets too.
V153 (P2 #5): the grips ALWAYS sit at the line's maximum visible extent —
             they never re-center when the focused page changes.
V153 (P2 #6): the committed zoom slice covers EVERY intersecting page — a
             synchronous filler (fresh bake or the page's OWN template) plus
             an async full-slice upgrade, one unified state key that includes
             the primary revision.
V153 (activation): re-activating re-centers the box on the document point
             under the SCREEN CENTER while keeping the session zoom level.
V153 (green-box visibility): the blue-box jump also glides the box back into
             the visible overview, and a blocked correction retries once.
V153 (P4): copy/paste preserves the PHYSICAL size across page formats
             (`clipboardSourceWidthMM` + `SelectionGeometry.scaled`).
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "153", f"VERSION must be 153, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV153.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV153App.swift"
assert app.is_file(), "V153 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
selection = (SRC / "SelectionGeometry.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()

# ---- #1: V152 freeze reverted, model-safe anchor re-fix in place ----
assert "freezeFingerScrollViewAtPresentation" not in notebook, \
    "the V152 presentation freeze must be fully reverted (it corrupted the scroll model)"
assert "presentation.bounds.origin" not in notebook, \
    "no code may read the scroll layer's presentation bounds any more"
assert "private func anchorModelToVisiblePaperIfNeeded()" in notebook
assert "anchorModelToVisiblePaperIfNeeded()\n        nativePaperMotionActive = false" in notebook, \
    "the anchor must run inside cancelPaperMotionForGesture BEFORE the motion flags clear"
assert "var displayedRect: CGRect?" in notebook, \
    "the visible rect must come from the motion coordinator's presentation source"
assert "dx < 400, dy < 400" in notebook, \
    "the sanity cap must reject untrusted visual samples (V151: stuck (0,0) origins)"
assert "guard !fingerScrollView.isDragging, !fingerScrollView.isZooming," in notebook, \
    "the anchor must never fight a live drag/pinch or UIKit deceleration"

# ---- P2 #1: return-line marks inside the green box always visible ----
assert "boxMarginLineLayer" in zoom and "boxRightMarginLineLayer" in zoom, \
    "green box must also mark the return lines"
assert "min(greenBox.maxX - 1.5, max(greenBox.minX + 1.5, screenX))" in zoom, \
    "marks must be clamped INTO the box so they are always visible"

# ---- P2 #2: full template signature reset key ----
assert "lastReturnLineTemplateKey" in notebook
assert "lastReturnLinePageWidth" not in notebook, \
    "the width-only key must be replaced by the full template signature"
assert "var standardWritingMarginMM: CGFloat?" in templates
assert "standardWritingMarginMM" in notebook

# ---- P2 #5: grips always at the line's maximum visible extent ----
assert "handleY = lineBottom" in zoom, \
    "grips must sit at the maximum visible extent of the line, never re-center"

# ---- P2 #6: unified two-page slice ----
assert "ensureZoomCommittedSlice" in notebook
assert "renderZoomNeighborPagesIfNeeded" not in notebook, \
    "the neighbor-only composite (blank-page bug) must be gone"
assert "zoomSliceStateKey" in notebook and "zoomIntersectingPageIdxs" in notebook
assert "zoomNeighborStateKey" not in notebook
assert "needsCrispUpgrade" in notebook, \
    "the filler must upgrade to the full async slice whenever a bake was stale/missing"
assert "scheduleZoomNeighborFullBake" in notebook and "scheduleZoomVectorCrispUp" in notebook
assert "PageTemplateRenderer.draw(template: pages[idx].template, in: ctx, frame: dest)" in notebook, \
    "a page without a fresh bake must draw its OWN template, never a flat color"
assert "zoomCommittedSliceKey" in notebook, \
    "a delivered slice must never be clobbered by a weaker composite"

# ---- activation: re-center on the screen center, keep the session level ----
assert "centerZoomRectOnCurrentOverview(keepWidth: true)" in notebook, \
    "re-activation must re-center on the screen center while keeping the zoom level"
assert "deriveTwoLineZoomWidth" in notebook and "twoLineDerived: true" in notebook, \
    "first activation after launch must derive a two-line zoom"

# ---- green box stays visible after writing/jumping ----
assert "zoomBoxVisibilityRetryPending" in notebook, \
    "a blocked box-visibility correction must retry once instead of being skipped"
assert "allowRetry: Bool = true" in notebook
jump = notebook.index("zoomViewState.commitAutoAdvanceJump(aspect: zoomAreaAspect,")
assert "ensureZoomBoxVisibleInOverview(animated: true)" in notebook[jump:jump + 2500], \
    "the blue-box jump must glide the green box back into the visible overview"

# ---- P4: physical copy/paste across formats ----
assert "clipboardSourceWidthMM" in notebook
assert "static func scaled(_ stroke: InkStroke, by k: CGFloat) -> InkStroke" in selection
assert "physicalCopy(of: stroke)" in notebook, \
    "paste must route every copied stroke through the physical scale"

# ---- V152 contracts that remain valid ----
assert "lastVisibleBandKey = -1" in notebook, \
    "passive rebuild invalidation on geometry changes must stay"
start = notebook.index("private func displaySize(for template: PageTemplateDescriptor) -> CGSize {")
end = notebook.index("private var documentLayout: DocumentPagesLayout", start)
display = notebook[start:end]
assert "maxW" not in display and "minW" not in display, \
    "the physical-size clamps must stay gone"
assert "let scale = baseW / 148.0" in display
assert "goodnotes.zoomPanelAreaHeight" in zoom and "goodnotes.zoomPanelPalmRestHeight" in zoom
assert "persistBarHeightsIfValid" in zoom
assert "hitsBubbleControl" in notebook

print("OK: V153 source contracts")
