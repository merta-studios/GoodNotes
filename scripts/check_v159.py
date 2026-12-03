#!/usr/bin/env python3
"""V159 source contracts.

V159 (P1): the cold-start anchor root cause — `scheduleColdStartAnchorIfNeeded`
           used to set `coldStartAnchorDone = true` BEFORE its async body ran,
           so ONE bail-out (a gesture in the same runloop turn, momentarily
           zero geometry) permanently and silently disabled the anchor: the
           first over-limit pan jumped on release and the first zoom release
           flickered while "everything only worked after the FIRST stroke".
           The flag is now set only after the FULL chain succeeded (geometry
           sync -> resting insets -> paper-motion anchor -> Metal base
           drawable -> adopt), and every bail re-arms a 0.25 s retry
           (`retryColdStartAnchor`). The over-limit return spring runs at
           omega 15 (was 11) and the resting-inset settle at 0.17 s (was
           0.22) — the limits pull back stronger/faster, globally.
V159 (P2): BOTH auto-advance return lines are ALWAYS drawn SOLID inside the
           green strip — at their true document position when it falls inside
           the preview slice, otherwise pinned to the matching strip edge
           (left line at the left edge, right line at the right edge). The old
           mapping only drew a line whose doc-X fell inside the narrow slice,
           which never happened for either margin — four versions of "both
           must be visible in the green box". No dashed line exists anywhere
           in the zoom panel, and the visible-area box keeps its two normal
           solid lines (`updateReturnLines`/`lowerReturnLines` untouched).
V159 (P2b): pencil-down runs a FULL projection re-sync (scene, alternate
           scene and overlay are correct from frame zero — the live line is
           visible on BOTH pages of the two-page box, not only after lift);
           the live-overlay gate no longer depends on `activePencil` (which is
           still nil at the exact pencil-down frame); and while a stroke is
           LIVE the committed slice is never replaced by a filler lacking a
           fresh bake for any intersecting page (the neighbour page no longer
           blinks empty while drawing on the other one).
V159 (P2c): the "scroll just enough" green-box correction uses a PERSISTENT
           retry (up to 8 attempts, 0.35 s apart) instead of the one-shot
           give-up — it works when a DIFFERENT page has focus or a motion
           lands mid-correction; it measures from the LIVE scroll state (no
           stale model frame -> no silent no-op) and computes insets/clamp
           with the ACTUAL zoom scale (the fully-zoomed-out state lands).
V159 (P4): one pan/zoom spring system. The zoom limits are the app's comfort
           bounds 1 ... `effectiveMaximumZoom` (exactly the `rubberBandZoom`
           range); releasing beyond a bound springs home with the strongest
           critically damped omega (19), an in-range settle keeps 17. The
           over-limit fact is latched on EVERY fingers-driven frame (pan and
           pinch), so the release can never start without its elastic
           evidence (the "Zoom FLACKERT beim Loslassen" flicker). The green
           zoom-area box's size/position springs use the SAME omega as the pan
           limits — one spring character, no special cases.
V159 (P5): the focused page's template/background no longer flickers when a
           page newly gains focus: the CATiledLayer-backed template view is
           NO LONGER REPLACED on a focus switch (a fresh empty tiled layer
           showed nothing for a frame — the "window flickers on and off"
           report). The view stays mounted, its `template` is switched in
           place and the layer's tiles are explicitly invalidated; the solid
           paper-coloured backing covers the single transition frame. Passive
           page slots take the same reuse path.
V159 (P6): Größe / Ausrichtung / Dicke are the EXISTING classic windows —
           `TemplateSettingsWindow` in its ORIGINAL non-hosted form (dimmed
           backdrop + rounded card + liquid-glass close button), presented
           right inside the "Mehr Vorlagen" overlay and duplicated, not
           re-hosted. The close button works, a tap outside closes, a
           DOWNWARD SWIPE closes, and the classic intro/close animations play.
           The V158 pen-bubble hosting (`showOverlaySettingsPanel`,
           `onRequestHostedSettingsPanel`) is deleted.
V159 (P7): Buntstift — the wax particle spacing follows the lead width: thin
           leads (0.1-0.9 mm) start from a much lower wax floor (more paper
           tooth between the grains; no more Vertigo look), leads >= ~1.5 mm
           keep the old curve. Hatching no longer draws two lines back to
           back: samples closer than 35 % of the lead width are merged before
           tessellation, so the ribbon is ONE continuous contact oval like the
           hover preview. The hover/CG preview follows the same reference
           scale (open grain on thin leads).
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

import sys
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "159", f"VERSION must be 159, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV159.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV159App.swift"
assert app.is_file(), "V159 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()
passive = (SRC / "MultiPageDocument.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()

# ---- P1: cold-start anchor + stronger global pull-back ----
assert "private static let ownedOverLimitReturnOmega: CGFloat = 15" in notebook, \
    "the over-limit return spring runs at omega 15 (V159: strongest pull-back)"
assert "omega: CGFloat = 17" in notebook, "the default spring omega is 17 (V159)"
assert "duration: 0.17" in notebook, "the resting-inset settle runs in 0.17 s (V159)"
assert "private var coldStartAnchorInFlight = false" in notebook
assert "private func retryColdStartAnchor()" in notebook, \
    "every cold-start bail re-arms a retry (no permanent silent exception)"
assert notebook.count("self.coldStartAnchorDone = true") == 1, \
    "the anchor flag is set EXACTLY ONCE — at the end of the full chain"
assert "private func syncFingerScrollViewGeometry()" in notebook
assert "self.syncFingerScrollViewGeometry()" in notebook, \
    "the cold-start chain runs the FULL geometry sync, never a partial one"

# ---- P2: both return lines always solid inside the green strip ----
assert "private func refreshAutoAdvanceReturnLines()" in zoom
assert "func addSolidLine(documentX: CGFloat, liesBehind: Bool, liesAhead: Bool)" in zoom, \
    "both lines draw solid — true position or edge-pinned (V159)"
assert "lineDashPattern" not in zoom, \
    "no dashed line may exist in the zoom panel (V159)"
assert zoom.count("layoutBluePreview()") >= 3, \
    "the strip relayouts unconditionally and re-feeds its lines"
assert "zoomViewPanel.updateAutoAdvanceReturnLines(docRect: stripDoc," in notebook

# ---- P2b: pencil-down re-sync, overlay gate, live-stroke slice guard ----
assert "let writingOnSecondaryPage = isZoomAreaDrawing &&" in notebook, \
    "the overlay gate no longer waits for `activePencil` (nil at pencil-down)"
assert "// V159 (P2b): FULL projection re-sync the moment the pencil lands." in notebook, \
    "pencil-down re-syncs the whole projection (both pages show live ink)"
assert "if isZoomAreaDrawing, zoomViewPanel.committedImageView.image != nil {" in notebook, \
    "a live stroke never lets an unfresh filler replace the slice"
assert "zoomBakedPageCache[idx]?.revision == rev" in notebook

# ---- P2c: persistent retry, live measurement, actual zoom scale ----
assert "private func ensureZoomBoxVisibleInOverview(animated: Bool, attempt: Int = 0)" in notebook
assert "if motionBlocked, attempt < 8, !zoomBoxVisibilityRetryPending {" in notebook, \
    "the correction retries persistently (works with another page focused)"
assert "doc = liveDocumentScreenFrame(from: fingerScrollView)" in notebook, \
    "the box is measured from the LIVE scroll state, never a stale model frame"
assert "let curZoom = max(0.5, fingerScrollView.zoomScale)" in notebook, \
    "insets/clamp use the ACTUAL zoom scale (fully-zoomed-out lands)"
assert "allowRetry" not in notebook, "the one-shot give-up flag is gone"

# ---- P4: one spring system for pan AND zoom ----
assert "max(1, fingerScrollView.zoomScale))" in notebook, \
    "the zoom release target clamps to the app's comfort limit 1 (rubberBand range)"
assert "let zoomOutOfRange = z < 1 - 0.0005 || z > effectiveMaximumZoom + 0.0005" in notebook
assert "let zoomOmega = zoomOutOfRange ? CGFloat(19) : CGFloat(17)" in notebook, \
    "beyond a zoom bound the return uses the strongest omega (19)"
assert notebook.count("Self.ownedOverLimitReturnOmega") >= 5, \
    "pan limits AND the green box's springs share the one omega"
assert "// V159 (P4): latch the over-limit fact on EVERY fingers-driven" in notebook
assert "// V159 (P4): same latch as the pinch path" in notebook, \
    "the pan path latches too — the release always has its elastic evidence"

# ---- P5: the tiled template view is reused, never replaced ----
assert "activePaperTemplateView.template = newTemplate" in notebook, \
    "the focus switch swaps the template in place (V159)"
assert "// V159 (P5): the user's suggested fix" in notebook
assert "tiled.clearContents()" in templates, \
    "the reused tiled layer invalidates its tiles on a template change"
assert "// V159 (P5): REUSE the tiled backing" in passive, \
    "passive slots reuse their tiled backing too"
assert "templateView.template = template" in passive

# ---- P6: the classic windows are duplicated inside the overlay ----
assert "let window = makeWindow(false)" in overlay, \
    "the ORIGINAL non-hosted classic window is presented (V159)"
assert "window.present(in: self)" in overlay
assert "window.dismiss(animated: animated)" in overlay
assert "var onRequestHostedSettingsPanel" not in overlay, \
    "the V158 pen-bubble hosting hooks are deleted"
assert "showOverlaySettingsPanel" not in notebook, \
    "the V158 hosted-settings bridge is deleted"
assert "@objc private func swipeDismissed(_ gesture: UISwipeGestureRecognizer)" in settings, \
    "the classic window dismisses on a downward swipe"
assert "swipe.direction = .down" in settings

# ---- P7: particle spacing follows the lead width, one oval per hatch ----
assert "var leadWidthPacked: UInt32 = 0" in shaders, \
    "the crayon vertex carries its lead width (same 32-byte layout)"
assert "static func packLeadWidth(_ width: CGFloat) -> UInt32" in shaders
assert "uint leadWidthPacked;" in shaders, "MSL vertex input matches the Swift layout"
assert "float leadWidth;" in shaders, "MSL stage-in carries the lead width"
assert "thinFloor = mix(0.86f, 0.52f, smoothstep(1.2f, 6.5f, leadWidth))" in shaders, \
    "thin leads open the wax floor; >= ~1.5 mm keeps the old curve"
assert tess.count("packLeadWidth(baseWidth)") == 12, \
    "EVERY crayon vertex construction packs the lead width"
assert "let mergeDist = max(0.35, width * 0.35)" in tess, \
    "near-duplicate samples merge before tessellation — ONE oval, no double line"
assert "let thinLead = max(0, min(1, (7.0 - diameter) / 5.5))" in grain, \
    "the CG/hover preview follows the same reference scale"

print("check_v159: all V159 source contracts passed")
